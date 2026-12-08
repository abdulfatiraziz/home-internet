import AppKit
import Foundation
import RouterKit
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    struct Sample: Identifiable {
        let id = UUID()
        let time: Date
        let home: Double        // all devices, down + up
        let mac: Double         // this Mac, down + up
    }

    struct DeviceRow: Identifiable {
        let id: String          // MAC
        let name: String
        let icon: String
        let link: String
        let ip: String
        let mbps: Double
        let totalBytes: UInt64
        let isThisMac: Bool
    }

    @Published var homeMbps: Double?            // whole home (sum of devices, down + up)
    @Published var macDown: Double?             // this Mac, measured on the Mac
    @Published var macUp: Double?
    @Published var pingMs: Double?
    @Published var history: [Sample] = []
    @Published var devices: [DeviceRow] = []
    @Published var offlineCount = 0
    @Published var routerError: String?         // router admin page not answering
    @Published var lastUpdate: Date?

    // Settings
    @Published var routerHost: String = UserDefaults.standard.string(forKey: "routerHost") ?? "192.168.0.1"
    @Published var planMbps: Double = UserDefaults.standard.object(forKey: "planMbps") as? Double ?? 100
    @Published var needsPassword = CommandLine.arguments.contains("--demo") ? false : !Secrets.hasPassword
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    static let interval: Double = 3
    private static let historyLength = 60       // 60 × 3 s = 3 minutes
    let demo = CommandLine.arguments.contains("--demo")

    private var archer: Archer
    private var last: Archer.Snapshot?
    private var lastLocal: (time: Date, rx: UInt64, tx: UInt64)?
    private var smoothed: [String: Double] = [:]
    private var pollTask: Task<Void, Never>?
    private var nextRouterTry = Date.distantPast
    private var names: [String: String] { UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:] }

    init() {
        archer = Archer(client: RouterClient(host: UserDefaults.standard.string(forKey: "routerHost") ?? "192.168.0.1"))
        if demo { needsPassword = false }
        PreviewDelegate.model = self
        // Turn on "open at login" the first time the app runs; the user can switch it off in Settings.
        if !UserDefaults.standard.bool(forKey: "didSetUpLogin"), !demo, Bundle.main.bundlePath.hasSuffix(".app") {
            UserDefaults.standard.set(true, forKey: "didSetUpLogin")
            setOpenAtLogin(true)
        }
    }

    // MARK: Settings

    func setOpenAtLogin(_ on: Bool) {
        loginItemError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginItemError = error.localizedDescription
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
    @Published var loginItemError: String?

    /// Saves settings. A nil/empty password keeps the saved one.
    func saveSettings(host: String, password: String?, plan: Double) throws {
        let host = host.trimmingCharacters(in: .whitespaces)
        if let password, !password.isEmpty { try Secrets.savePassword(password) }
        UserDefaults.standard.set(host, forKey: "routerHost")
        UserDefaults.standard.set(plan, forKey: "planMbps")
        let old = archer
        Task { await old.client.logout() }
        archer = Archer(client: RouterClient(host: host))
        routerHost = host
        planMbps = plan
        needsPassword = !Secrets.hasPassword
        last = nil
        smoothed = [:]
        devices = []
        homeMbps = nil
        retryNow()
    }

    // MARK: Panel visibility (poll only while open; log out on close so the router page stays usable)

    func panelOpened() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(Self.interval))
            }
        }
    }

    func panelClosed() {
        pollTask?.cancel(); pollTask = nil
        last = nil
        lastLocal = nil
        if !demo { Task { await archer.client.logout() } }
    }

    func retryNow() {
        nextRouterTry = .distantPast
        routerError = nil
        Task { await tick() }
    }

    // MARK: Rename

    func rename(_ row: DeviceRow) {
        let alert = NSAlert()
        alert.messageText = "Rename device"
        alert.informativeText = row.ip
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = row.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Reset")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        var map = names
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let n = field.stringValue.trimmingCharacters(in: .whitespaces)
            map[row.id] = n.isEmpty ? nil : n
        case .alertThirdButtonReturn:
            map[row.id] = nil
        default: return
        }
        UserDefaults.standard.set(map, forKey: "names")
        if let snap = last { devices = rows(snap, rates: smoothed) }
    }

    // MARK: Polling

    private func tick() async {
        async let ping = Self.ping()
        measureThisMac()
        if demo { fillDemo() }
        else if !needsPassword, Date() >= nextRouterTry { await pollRouter() }
        pingMs = await ping
        let home = homeMbps ?? 0
        history.append(Sample(time: Date(), home: routerError == nil ? home : 0, mac: (macDown ?? 0) + (macUp ?? 0)))
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }

    /// This Mac's own speed from its network interface — works even when the router page doesn't.
    private func measureThisMac() {
        guard let now = Self.localCounters(host: routerHost) else { return }
        if let p = lastLocal {
            let dt = Date().timeIntervalSince(p.time)
            macDown = Archer.mbps(p.rx, now.rx, seconds: dt)
            macUp = Archer.mbps(p.tx, now.tx, seconds: dt)
        }
        lastLocal = (Date(), now.rx, now.tx)
    }

    private func pollRouter() async {
        do {
            let snap = try await archer.snapshot()
            if let prev = last {
                let dt = snap.time.timeIntervalSince(prev.time)
                for (mac, bytes) in snap.bytesByMac {
                    let r = Archer.mbps(prev.bytesByMac[mac] ?? bytes, bytes, seconds: dt)
                    smoothed[mac] = 0.6 * r + 0.4 * (smoothed[mac] ?? r)    // calm the jumps a little
                }
                let active = Set(snap.devices.filter(\.active).map(\.mac))
                homeMbps = smoothed.filter { active.contains($0.key) }.values.reduce(0, +)
            }
            devices = rows(snap, rates: smoothed)
            offlineCount = snap.devices.filter { !$0.active }.count
            last = snap
            lastUpdate = Date()
            routerError = nil
        } catch {
            routerError = error.localizedDescription
            homeMbps = nil
            nextRouterTry = Date().addingTimeInterval(20)       // back off so a busy router can recover
        }
    }

    private func rows(_ snap: Archer.Snapshot, rates: [String: Double]) -> [DeviceRow] {
        let myIP = Archer.localIP(sameSubnetAs: routerHost)
        let custom = names
        return snap.devices.filter(\.active).map { d in
            let isMe = myIP != nil && d.ip == myIP
            let name = custom[d.mac] ?? (isMe ? "This Mac" : Self.pretty(d.name))
            return DeviceRow(id: d.mac, name: name, icon: Self.icon(for: d.name, isThisMac: isMe), link: d.link,
                             ip: d.ip, mbps: rates[d.mac] ?? 0, totalBytes: snap.bytesByMac[d.mac] ?? 0, isThisMac: isMe)
        }
        .sorted { ($0.mbps, $0.totalBytes) > ($1.mbps, $1.totalBytes) }
    }

    /// `--demo`: made-up devices for screenshots when the router isn't needed.
    private func fillDemo() {
        let t = Date().timeIntervalSince1970
        func wave(_ base: Double, _ amp: Double, _ speed: Double) -> Double { max(0, base + amp * sin(t / speed)) }
        let list: [(String, String, String, Double, UInt64, Bool)] = [
            ("Living Room TV", "tv", "", wave(31, 9, 7), 4_820_000_000, false),
            ("This Mac", "laptopcomputer", "", wave(8, 4, 5), 2_630_000_000, true),
            ("Sam's iPhone", "iphone", "", wave(2.4, 1.5, 4), 812_000_000, false),
            ("iPad", "ipad.landscape", "", wave(0.6, 0.4, 3), 356_000_000, false),
            ("Work Laptop", "laptopcomputer", "", 0.0, 1_200_000, false),
        ]
        devices = list.enumerated().map { i, d in
            DeviceRow(id: "demo\(i)", name: d.0, icon: d.1, link: d.2, ip: "192.168.0.\(100 + i)",
                      mbps: d.3, totalBytes: d.4, isThisMac: d.5)
        }.sorted { $0.mbps > $1.mbps }
        homeMbps = devices.reduce(0) { $0 + $1.mbps }
        offlineCount = 4
        routerError = nil
        lastUpdate = Date()
        macDown = wave(9, 3, 5); macUp = wave(1.1, 0.6, 3)
    }

    /// "Sams-Pixel-8a" → "Sam's Pixel 8a", "Alex-s-iPad" → "Alex's iPad"
    static func pretty(_ host: String) -> String {
        var s = host.replacingOccurrences(of: "-s-", with: "'s ")
        if let r = s.range(of: #"^([A-Z][a-z]+)s-"#, options: .regularExpression) {
            s.replaceSubrange(r, with: String(s[r].dropLast(2)) + "'s ")
        }
        return s.replacingOccurrences(of: "-", with: " ")
    }

    static func icon(for host: String, isThisMac: Bool) -> String {
        let h = host.lowercased()
        func has(_ words: String...) -> Bool { words.contains { h.contains($0) } }
        if has("imac", "mini", "desktop", "-pc") { return "desktopcomputer" }
        if isThisMac || has("air", "macbook", "mbp", "laptop") { return "laptopcomputer" }
        if has("pad", "tab") { return "ipad.landscape" }
        if has("tv", "fire", "chromecast", "roku") { return "tv" }
        if has("watch") { return "applewatch" }
        if has("iphone", "pixel", "galaxy", "redmi", "note", "phone", "oneplus", "vivo", "oppo", "realme", "poco", "moto", "nokia") { return "iphone" }
        return "network"
    }

    /// Bytes in/out on this Mac's Wi-Fi/Ethernet interface (32-bit counters; Archer.mbps handles the wrap).
    static func localCounters(host: String) -> (rx: UInt64, tx: UInt64)? {
        guard let ip = Archer.localIP(sameSubnetAs: host) else { return nil }
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ifname: String?
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0,
               String(cString: host) == ip { ifname = String(cString: p.pointee.ifa_name) }
        }
        guard let ifname else { return nil }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: p.pointee.ifa_name) == ifname,
                  let data = p.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            return (UInt64(data.pointee.ifi_ibytes), UInt64(data.pointee.ifi_obytes))
        }
        return nil
    }

    nonisolated static func ping() async -> Double? {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/sbin/ping")
            p.arguments = ["-c", "3", "-i", "0.2", "-t", "3", "1.1.1.1"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            do { try p.run() } catch { return nil }
            p.waitUntilExit()
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            guard let line = out.split(separator: "\n").last(where: { $0.contains("min/avg") }),
                  let nums = line.split(separator: "=").last?.split(separator: "/"), nums.count >= 2 else { return nil }
            return Double(nums[1].trimmingCharacters(in: .whitespaces))
        }.value
    }
}
