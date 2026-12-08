import Foundation
import Security

/// Talks to a TP-Link router with the "cgi" web firmware (tested: Archer C20 v5) the same way its web page does.
///
/// Protocol (worked out from the router's own login.htm / proxy.js pages):
/// - every request needs a browser User-Agent and `Referer: http://<router>/` (otherwise 403)
/// - POST /cgi/getParm  -> RSA public key (`ee`, `nn`)
/// - POST /cgi/login?UserName=RSA("admin")&Passwd=RSA(base64(password))&Action=1&LoginStatus=0
/// - GET  /             -> page contains `token="..."`, sent back as the `TokenID` header
/// - POST /cgi?<a>&<b>  with body `[OID#stack#pstack]index,attrCount\r\n` + `attr=value\r\n` lines
///   actions: 1 get, 2 set, 3 add, 4 delete, 5 get list, 7 operation (reboot), 8 cgi (logout)
public actor RouterClient {
    public enum Act: Int { case get = 1, set = 2, add = 3, del = 4, list = 5, op = 7, cgi = 8 }

    public struct Request {
        public var act: Act
        public var oid: String
        public var stack: String
        public var attrs: [String]
        public init(_ act: Act, _ oid: String, stack: String = "0,0,0,0,0,0", attrs: [String] = []) {
            self.act = act; self.oid = oid; self.stack = stack; self.attrs = attrs
        }
    }

    public struct Entry {
        public let stack: String
        public let index: Int
        public var fields: [String: String]
        public subscript(_ k: String) -> String? { fields[k] }
        public func int(_ k: String) -> Int { Int(fields[k] ?? "") ?? 0 }
    }

    public struct RouterError: LocalizedError {
        public let message: String
        public init(_ m: String) { message = m }
        public var errorDescription: String? { message }
    }

    public let host: String
    private let password: () throws -> String
    private let session: URLSession
    private var token: String?

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"

    public init(host: String = "192.168.0.1", password: @escaping () throws -> String = Secrets.routerPassword) {
        self.host = host
        self.password = password
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Referer": "http://\(host)/"]
        session = URLSession(configuration: cfg)
    }

    public var isLoggedIn: Bool { token != nil }

    // MARK: HTTP

    private func http(_ method: String, _ path: String, body: String? = nil, headers: [String: String] = [:]) async throws -> String {
        guard let url = URL(string: "http://\(host)\(path)") else { throw RouterError("bad url") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let body { req.httpBody = Data(body.utf8); req.setValue("text/plain", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw RouterError("router answered HTTP \(code) for \(path)") }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Login

    public func login() async throws {
        token = nil
        let parm = try await http("POST", "/cgi/getParm")
        guard let ee = Self.match(#"ee="([0-9a-fA-F]+)""#, parm), let nn = Self.match(#"nn="([0-9a-fA-F]+)""#, parm) else {
            throw RouterError("router did not send its login key")
        }
        let pw = try password()
        let name = try RSA.encryptHex("admin", modulusHex: nn, exponentHex: ee)
        let auth = try RSA.encryptHex(Data(pw.utf8).base64EncodedString(), modulusHex: nn, exponentHex: ee)
        _ = try await http("POST", "/cgi/login?UserName=\(name)&Passwd=\(auth)&Action=1&LoginStatus=0")
        let page = try await http("GET", "/")
        guard let t = Self.match(#"token\s*=\s*"([^"]+)""#, page) else {
            throw RouterError("login failed (wrong password, or router locked after too many tries)")
        }
        token = t
    }

    public func logout() async {
        guard token != nil else { return }
        _ = try? await raw([Request(.cgi, "/cgi/logout")])
        token = nil
    }

    // MARK: Requests

    private func raw(_ reqs: [Request]) async throws -> String {
        guard let token else { throw RouterError("not logged in") }
        let path = "/cgi?" + reqs.map { String($0.act.rawValue) }.joined(separator: "&")
        var body = ""
        for (i, r) in reqs.enumerated() {
            body += "[\(r.oid)#\(r.stack)#0,0,0,0,0,0]\(i),\(r.attrs.count)\r\n"
            for a in r.attrs { body += a + "\r\n" }
        }
        return try await http("POST", path, body: body, headers: ["TokenID": token])
    }

    /// Runs requests, logging in first (and once more if the session expired).
    @discardableResult
    public func run(_ reqs: [Request]) async throws -> [Entry] {
        if token == nil { try await login() }
        var text: String?
        do { text = try await raw(reqs) }
        catch let e as URLError where e.code == .timedOut || e.code == .cannotConnectToHost {
            throw e                                   // router busy/down: don't pile on with a re-login
        } catch { text = nil }
        if text == nil || !(text!.contains("[error]")) {
            try await login()
            text = try await raw(reqs)
        }
        let (entries, err) = Self.parse(text ?? "")
        if err != 0 { throw RouterError("router error \(err)") }
        return entries
    }

    public static func parse(_ text: String) -> ([Entry], Int) {
        var out: [Entry] = []
        var err = -1
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("[error]") {
                err = Int(line.dropFirst(7)) ?? -1
            } else if line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let stack = String(line[line.index(after: line.startIndex)..<close])
                let idx = Int(line[line.index(after: close)...]) ?? 0
                out.append(Entry(stack: stack, index: idx, fields: [:]))
            } else if let eq = line.firstIndex(of: "="), !out.isEmpty {
                out[out.count - 1].fields[String(line[..<eq])] = String(line[line.index(after: eq)...])
            }
        }
        return (out, err)
    }

    static func match(_ pattern: String, _ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}

// MARK: - RSA (PKCS#1 v1.5, same as the router's encrypt.js)

enum RSA {
    static func encryptHex(_ text: String, modulusHex: String, exponentHex: String) throws -> String {
        let n = Data(hex: modulusHex), e = Data(hex: exponentHex)
        let der = DER.sequence([DER.integer(n), DER.integer(e)])
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: n.drop(while: { $0 == 0 }).count * 8,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error) else {
            throw RouterClient.RouterError("could not read router key")
        }
        guard let c = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, Data(text.utf8) as CFData, &error) as Data? else {
            throw RouterClient.RouterError("could not encrypt login")
        }
        // JS BigInteger.toString(16) drops leading zeros, then pads to an even length.
        var hex = c.map { String(format: "%02x", $0) }.joined()
        while hex.hasPrefix("00") { hex.removeFirst(2) }
        return hex
    }
}

enum DER {
    static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }
    static func integer(_ d: Data) -> Data {
        var b = [UInt8](d.drop(while: { $0 == 0 }))
        if b.isEmpty { b = [0] }
        if b[0] & 0x80 != 0 { b.insert(0, at: 0) }
        return Data([0x02] + length(b.count) + b)
    }
    static func sequence(_ items: [Data]) -> Data {
        let body = items.reduce(Data(), +)
        return Data([0x30] + length(body.count)) + body
    }
}

extension Data {
    init(hex: String) {
        var d = Data()
        var s = hex.count % 2 == 1 ? "0" + hex : hex
        while !s.isEmpty {
            let byte = s.prefix(2); s.removeFirst(2)
            d.append(UInt8(byte, radix: 16) ?? 0)
        }
        self = d
    }
}

// MARK: - Secrets

/// Router password storage: the macOS Keychain (set from the app), or the `ROUTER_PASSWORD`
/// environment variable (handy for the CLI). Never logged.
public enum Secrets {
    static let service = "Home Internet"
    static let account = "router-admin"

    public static func routerPassword() throws -> String {
        if let env = ProcessInfo.processInfo.environment["ROUTER_PASSWORD"], !env.isEmpty { return env }
        if let saved = readKeychain() { return saved }
        throw RouterClient.RouterError("No router password yet. Open Home Internet and enter it, or set ROUTER_PASSWORD.")
    }

    public static var hasPassword: Bool {
        if let env = ProcessInfo.processInfo.environment["ROUTER_PASSWORD"], !env.isEmpty { return true }
        // Existence check only (no secret data), so it never triggers a Keychain prompt.
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnAttributes as String: true]
        var out: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess
    }

    public static func savePassword(_ password: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrLabel as String] = "Home Internet (router admin password)"
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw RouterClient.RouterError("Couldn't save to Keychain (\(status))") }
    }

    private static func readKeychain() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
