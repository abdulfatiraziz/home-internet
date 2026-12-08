import Foundation
import RouterKit

// routerctl status | usage [seconds] | raw OID   (read-only)
// Router: ROUTER_HOST (default 192.168.0.1). Password: ROUTER_PASSWORD, or the one saved by the app in Keychain.
let args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "status"
let host = ProcessInfo.processInfo.environment["ROUTER_HOST"] ?? "192.168.0.1"
let archer = Archer(client: RouterClient(host: host))

func fmt(_ x: Double) -> String { String(format: "%.1f", x) }

do {
    switch cmd {
    case "status":
        let s = try await archer.snapshot()
        print("This Mac: \(Archer.localIP(sameSubnetAs: host) ?? "?")")
        for d in s.devices where d.active {
            let gb = Double(s.bytesByMac[d.mac] ?? 0) / 1e9
            print("  \(d.name) (\(d.ip), \(d.link)): \(String(format: "%.2f", gb)) GB since router restart")
        }
    case "usage":
        let secs = Double(args.dropFirst().first ?? "5") ?? 5
        let a = try await archer.snapshot()
        try await Task.sleep(for: .seconds(secs))
        let b = try await archer.snapshot()
        let dt = b.time.timeIntervalSince(a.time)
        print("Internet: down \(fmt(Archer.mbps(a.wanRx, b.wanRx, seconds: dt))) Mbps, up \(fmt(Archer.mbps(a.wanTx, b.wanTx, seconds: dt))) Mbps")
        let names = Dictionary(b.devices.map { ($0.mac, $0.name) }, uniquingKeysWith: { x, _ in x })
        for (mac, v) in b.bytesByMac {
            let r = Archer.mbps(a.bytesByMac[mac] ?? v, v, seconds: dt)
            if r >= 0.05 { print("  \(names[mac] ?? mac): \(fmt(r)) Mbps") }
        }
    case "raw":   // for exploring other models; unknown OIDs can make the router's web page hang for a while
        guard args.count > 1 else { print("usage: routerctl raw OID"); exit(2) }
        for e in try await archer.client.run([.init(.list, args[1])]) { print(e.stack, e.fields) }
    default:
        print("usage: routerctl status | usage [sec] | raw OID")
        exit(2)
    }
    await archer.client.logout()
} catch {
    await archer.client.logout()
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
