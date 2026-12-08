import Foundation
import Darwin

/// Read-only views of the TP-Link Archer C20 used by Home Internet, built on RouterClient.
public struct Archer {
    public let client: RouterClient
    public init(client: RouterClient = RouterClient()) { self.client = client }

    public struct Device: Identifiable, Hashable {
        public var id: String { mac }
        public let mac: String
        public let name: String
        public let ip: String
        public let active: Bool
        /// "5 GHz", "2.4 GHz" or "LAN port" (cable, or a Wi-Fi box/extender plugged into the router)
        public let link: String
    }

    public struct Snapshot {
        public let time: Date
        public let wanRx: UInt64, wanTx: UInt64          // bytes, 32-bit counters (wrap)
        public let devices: [Device]
        public let bytesByMac: [String: UInt64]          // down+up per device since the router's stats reset
    }

    public func snapshot() async throws -> Snapshot {
        let e = try await client.run([
            .init(.list, "WAN_ETH_INTF_STATS"),
            .init(.list, "LAN_HOST_ENTRY", attrs: ["IPAddress", "MACAddress", "hostName", "active", "X_TP_ConnIntf"]),
            .init(.list, "STAT_ENTRY", attrs: ["macAddress", "totalBytes"]),
        ])
        let wan = e.first { $0.index == 0 }
        var devices: [Device] = []
        var bytes: [String: UInt64] = [:]
        for x in e where x.index == 1 {
            guard let mac = x["MACAddress"], !mac.isEmpty else { continue }
            let intf = x["X_TP_ConnIntf"] ?? ""
            let link = intf.contains("5") ? "5 GHz" : intf.contains("2.4") || intf.contains("2G") ? "2.4 GHz" : "LAN port"
            devices.append(Device(mac: mac.uppercased(), name: x["hostName"] ?? "?", ip: x["IPAddress"] ?? "",
                                  active: x["active"] == "1", link: link))
        }
        for x in e where x.index == 2 {
            if let mac = x["macAddress"] { bytes[mac.uppercased()] = UInt64(x["totalBytes"] ?? "") ?? 0 }
        }
        return Snapshot(time: Date(),
                        wanRx: UInt64(wan?["bytesReceived"] ?? "") ?? 0,
                        wanTx: UInt64(wan?["bytesSent"] ?? "") ?? 0,
                        devices: devices, bytesByMac: bytes)
    }

    /// Mbps between two counter readings (handles 32-bit wrap).
    public static func mbps(_ a: UInt64, _ b: UInt64, seconds: Double) -> Double {
        guard seconds > 0.5 else { return 0 }
        let delta = b >= a ? b - a : (b + (1 << 32)) - a
        return Double(delta) * 8 / seconds / 1_000_000
    }

    /// This Mac's IPv4 address on the router's network (e.g. 192.168.0.100).
    public static func localIP(sameSubnetAs router: String = "192.168.0.1") -> String? {
        let prefix = router.split(separator: ".").prefix(3).joined(separator: ".") + "."
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if ip.hasPrefix(prefix) { return ip }
            }
        }
        return nil
    }
}
