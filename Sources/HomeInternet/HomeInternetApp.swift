import AppKit
import Charts
import RouterKit
import SwiftUI

@main
struct HomeInternetApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor(PreviewDelegate.self) private var delegate

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--make-iconset"), i + 1 < args.count {
            do { try Logo.writeIconset(to: args[i + 1]); exit(0) } catch { print(error); exit(1) }
        }
        // `HomeInternet --save-password < file`: store the router password (first line of stdin) in Keychain.
        if args.contains("--save-password") {
            let pw = (readLine(strippingNewline: true) ?? "").trimmingCharacters(in: .whitespaces)
            guard !pw.isEmpty else { print("No password on stdin"); exit(1) }
            do { try Secrets.savePassword(pw); print("Saved to Keychain"); exit(0) } catch { print(error.localizedDescription); exit(1) }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(model)
        } label: {
            Image(nsImage: Logo.menuBarImage())
        }
        .menuBarExtraStyle(.window)
    }
}

/// `HomeInternet --preview` also shows the panel in a normal window (for screenshots/testing).
final class PreviewDelegate: NSObject, NSApplicationDelegate {
    static weak var model: AppModel?
    var window: NSWindow?
    func applicationDidFinishLaunching(_ n: Notification) {
        guard CommandLine.arguments.contains("--preview") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let model = Self.model else { return }
            let w = NSWindow(contentRect: NSRect(x: 200, y: 120, width: 380, height: 700),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.title = ""
            let host = NSHostingView(rootView: PanelView().environmentObject(model)
                .background(VisualEffect()))
            w.contentView = host
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.window = w
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - Style

private let brandTop = Color(nsColor: Logo.top)
private let brandBottom = Color(nsColor: Logo.bottom)
private let brand = LinearGradient(colors: [brandTop, brandBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
private let macColor = Color(red: 0.45, green: 0.95, blue: 0.85)
private let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .green, .indigo, .mint, .red, .cyan]

private func color(for id: String) -> Color {
    palette[id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % palette.count]
}

func fmtMbps(_ x: Double) -> String {
    x < 0.05 ? "0 Mbps" : x < 10 ? String(format: "%.1f Mbps", x) : String(format: "%.0f Mbps", x)
}

private func fmtNumber(_ x: Double?) -> String {
    guard let x else { return "–" }
    return x < 10 ? String(format: "%.1f", x) : String(format: "%.0f", x)
}

private let timeFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "h:mm:ss a"
    return f
}()

// MARK: - Panel

struct PanelView: View {
    @EnvironmentObject var m: AppModel
    @State private var showSettings = CommandLine.arguments.contains("--show-settings")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if m.needsPassword || showSettings {
                SettingsCard(onDone: { showSettings = false })
            } else {
                hero
            }
            if m.needsPassword || showSettings {
                EmptyView()
            } else if m.routerError != nil {
                routerDownCard
            } else {
                if let top = topUser { topCard(top) }
                devicesSection
            }
            footer
        }
        .padding(16)
        .frame(width: 380)
        .onAppear { m.panelOpened() }
        .onDisappear { m.panelClosed() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: Logo.markImage(points: 19))
                .frame(width: 34, height: 34)
                .background(brand, in: RoundedRectangle(cornerRadius: 9))
                .shadow(color: brandBottom.opacity(0.35), radius: 4, y: 2)
            VStack(alignment: .leading, spacing: 1) {
                Text("Home Internet").font(.headline)
                Text("\(Int(m.planMbps)) Mbps plan · router \(m.routerHost)").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                    .shadow(color: statusColor.opacity(0.8), radius: 3)
                Text(statusText).font(.caption.weight(.medium))
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(.quaternary.opacity(0.6), in: Capsule())
        }
    }

    private var statusColor: Color {
        guard let p = m.pingMs else { return .gray }
        return p < 40 ? .green : p < 100 ? .yellow : .orange
    }

    private var statusText: String {
        guard let p = m.pingMs else { return "Checking…" }
        return "Online · \(Int(p.rounded())) ms"
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("WHOLE HOME NOW").font(.system(size: 10, weight: .semibold)).tracking(0.8).opacity(0.75)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        let value = m.routerError == nil ? m.homeMbps : nil
                        Text(fmtNumber(value))
                            .font(.system(size: 44, weight: value == nil ? .light : .bold, design: .rounded).monospacedDigit())
                            .opacity(value == nil ? 0.5 : 1)
                            .contentTransition(.numericText())
                            .animation(.snappy, value: m.homeMbps)
                        Text("Mbps").font(.callout.weight(.medium)).opacity(0.75)
                    }
                }
                Spacer()
                gauge
            }
            chart
            HStack(spacing: 8) {
                pill(icon: "laptopcomputer", text: "This Mac")
                pill(icon: "arrow.down", text: m.macDown.map(fmtMbps) ?? "–")
                pill(icon: "arrow.up", text: m.macUp.map(fmtMbps) ?? "–")
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(brand)
                RoundedRectangle(cornerRadius: 18)
                    .fill(RadialGradient(colors: [.white.opacity(0.22), .clear], center: .topLeading, startRadius: 0, endRadius: 260))
                RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.15))
            }
            .shadow(color: brandBottom.opacity(0.35), radius: 12, y: 6)
        }
    }

    private var gauge: some View {
        let share = min((m.homeMbps ?? 0) / m.planMbps, 1)
        return ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: 7)
            Circle().trim(from: 0, to: m.routerError == nil ? share : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.snappy, value: share)
            VStack(spacing: -2) {
                Text(m.routerError == nil && m.homeMbps != nil ? "\(Int((share * 100).rounded()))%" : "–")
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                Text("of plan").font(.system(size: 9)).opacity(0.75)
            }
        }
        .frame(width: 62, height: 62)
    }

    private func pill(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium).monospacedDigit())
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.white.opacity(0.16), in: Capsule())
    }

    private var chart: some View {
        Chart {
            ForEach(m.history) { s in
                AreaMark(x: .value("t", s.time), y: .value("Mbps", s.home), series: .value("k", "home"))
                    .foregroundStyle(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("t", s.time), y: .value("Mbps", s.home), series: .value("k", "home"))
                    .foregroundStyle(.white).interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                LineMark(x: .value("t", s.time), y: .value("Mbps", s.mac), series: .value("k", "mac"))
                    .foregroundStyle(macColor).interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .chartXAxis(.hidden)
        .chartYScale(domain: 0...max(10, (m.history.map { max($0.home, $0.mac) }.max() ?? 0) * 1.2))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(.white.opacity(0.15))
                AxisValueLabel().font(.system(size: 9)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(height: 70)
        .overlay {
            if m.history.count < 2 {
                Text("Measuring…").font(.caption).opacity(0.7)
            }
        }
    }

    // MARK: Router not answering

    private var routerDownCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.router")
                    .font(.title3).foregroundStyle(.orange)
                    .frame(width: 36, height: 36)
                    .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("The router isn't answering").font(.subheadline.bold())
                    Text(m.pingMs != nil ? "Your internet is working. Only the router's settings page is stuck."
                                         : "The router's settings page doesn't reply.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Fix: unplug the router's power for 10 seconds, then plug it back in. Internet is off for about 2 minutes.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { m.retryNow() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                Spacer()
                Text("Retries every 20 s").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.orange.opacity(0.2)))
    }

    // MARK: Top user

    private var topUser: AppModel.DeviceRow? {
        guard let top = m.devices.first, top.mbps >= 1 else { return nil }
        return top
    }

    private func topCard(_ d: AppModel.DeviceRow) -> some View {
        let total = m.devices.reduce(0) { $0 + $1.mbps }
        let share = total > 0 ? d.mbps / total : 0
        return HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Avatar(icon: d.icon, color: color(for: d.id), size: 40)
                Image(systemName: "flame.fill")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.orange.gradient, in: Circle())
                    .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Using the most").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((share * 100).rounded()))% of traffic").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(d.name).font(.headline).lineLimit(1)
                    Spacer()
                    Text(fmtMbps(d.mbps)).font(.headline.monospacedDigit())
                }
                ShareBar(value: share, color: .orange)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: Devices

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Devices").font(.subheadline.bold())
                Text("\(m.devices.count) online").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("right-click to rename").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4).padding(.bottom, 6)
            if m.devices.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("Reading the router…") }
                    .font(.caption).foregroundStyle(.secondary).padding(8)
            }
            let maxRate = max(m.devices.map(\.mbps).max() ?? 0, 1)
            ForEach(m.devices) { d in
                DeviceRowView(d: d, maxRate: maxRate)
                    .contextMenu { Button("Rename…") { m.rename(d) } }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button { if let u = URL(string: "http://\(m.routerHost)") { NSWorkspace.shared.open(u) } } label: {
                Image(systemName: "safari")
            }
            .help("Open the router's page")
            Button { showSettings.toggle() } label: { Image(systemName: "gearshape") }
                .help("Settings")
            if m.offlineCount > 0 && m.routerError == nil {
                Text("· \(m.offlineCount) offline").foregroundStyle(.tertiary)
            }
            Spacer()
            if let t = m.lastUpdate { Text(timeFormat.string(from: t)).foregroundStyle(.tertiary).monospacedDigit() }
            Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
        }
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

// MARK: - Settings

struct SettingsCard: View {
    @EnvironmentObject var m: AppModel
    var onDone: () -> Void
    @State private var host = ""
    @State private var password = ""
    @State private var plan = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: m.needsPassword ? "key.fill" : "gearshape.fill")
                    .font(.title3).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(brand, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.needsPassword ? "Connect your router" : "Settings").font(.subheadline.bold())
                    Text(m.needsPassword ? "Enter the password you use for the router's settings page. It's saved in your Mac's Keychain."
                                         : "Leave the password empty to keep the saved one.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            field("Router address") { TextField("192.168.0.1", text: $host) }
            field("Admin password") { SecureField(m.needsPassword ? "Password" : "•••••••• (saved)", text: $password) }
            field("Internet plan (Mbps)") { TextField("100", text: $plan) }
            Toggle(isOn: Binding(get: { m.openAtLogin }, set: { m.setOpenAtLogin($0) })) {
                Text("Open at login").font(.caption)
            }
            .toggleStyle(.switch).controlSize(.mini)
            if let e = error ?? m.loginItemError {
                Text(e).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Read-only: never changes the router.").font(.caption2).foregroundStyle(.tertiary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                if !m.needsPassword { Button("Cancel") { onDone() }.controlSize(.small) }
                Button(m.needsPassword ? "Connect" : "Save") { save() }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .keyboardShortcut(.defaultAction)
                    .disabled(m.needsPassword && password.isEmpty)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
        .onAppear {
            host = m.routerHost
            plan = String(Int(m.planMbps))
        }
    }

    private func field<F: View>(_ label: String, @ViewBuilder _ content: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            content().textFieldStyle(.roundedBorder).font(.callout)
        }
    }

    private func save() {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, !h.contains("/"), !h.contains(" ") else { error = "Enter an address like 192.168.0.1"; return }
        guard let p = Double(plan.trimmingCharacters(in: .whitespaces)), p > 0 else { error = "Enter your plan speed in Mbps, like 100"; return }
        do {
            try m.saveSettings(host: h, password: password.isEmpty ? nil : password, plan: p)
            password = ""
            error = nil
            onDone()
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Pieces

struct Avatar: View {
    let icon: String
    let color: Color
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.3))
    }
}

struct ShareBar: View {
    let value: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary.opacity(0.7))
                Capsule().fill(color.gradient)
                    .frame(width: value > 0.001 ? max(4, g.size.width * min(value, 1)) : 0)
            }
        }
        .frame(height: 5)
        .animation(.snappy, value: value)
    }
}

struct DeviceRowView: View {
    let d: AppModel.DeviceRow
    let maxRate: Double
    @State private var hover = false

    var body: some View {
        let c = color(for: d.id)
        HStack(spacing: 11) {
            Avatar(icon: d.icon, color: d.isThisMac ? .accentColor : c)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(d.name).font(.callout.weight(.medium)).lineLimit(1)
                    if d.isThisMac {
                        Text("YOU").font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Text(fmtMbps(d.mbps)).font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(d.mbps >= 0.1 ? .primary : .tertiary)
                }
                ShareBar(value: d.mbps / maxRate, color: d.isThisMac ? .accentColor : c)
                HStack {
                    Text(d.ip)
                    Spacer()
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(d.totalBytes), countStyle: .decimal)) since restart")
                        .monospacedDigit()
                }
                .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 7).padding(.horizontal, 6)
        .background(hover ? Color.secondary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .onHover { hover = $0 }
    }
}
