import AppKit
import SwiftUI

struct PopoverActions {
    var settings: () -> Void = {}
    var close: () -> Void = {}
}

/// The dropdown: one module's details, or an overview of all of them in combined mode.
struct PopoverView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var preferences: Preferences
    let modules: [Module]
    var actions = PopoverActions()
    @State var selected: Module?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let module = selected ?? (modules.count == 1 ? modules.first : nil) {
                HStack(spacing: 6) {
                    if modules.count > 1 {
                        Button { selected = nil } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.borderless).accessibilityLabel("Back to overview")
                    }
                    Text(module.title).font(.headline)
                }
                DetailView(module: module, monitor: monitor, settings: preferences.settings)
            } else {
                ForEach(modules) { module in
                    Button { selected = module } label: { OverviewRow(module: module, monitor: monitor, settings: preferences.settings) }
                        .buttonStyle(.plain)
                }
            }
            Divider()
            HStack {
                Button("Activity Monitor") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                    actions.close()
                }
                Spacer()
                Button { actions.settings() } label: { Image(systemName: "gearshape") }.help("Settings").accessibilityLabel("Settings")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.help("Quit Thump").accessibilityLabel("Quit Thump")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 290)
    }
}

private struct OverviewRow: View {
    let module: Module
    @ObservedObject var monitor: Monitor
    let settings: Settings

    var body: some View {
        let s = monitor.snapshot, color = Color(nsColor: NSColor(hex: settings[module].color))
        HStack(spacing: 8) {
            Image(systemName: module.symbol).foregroundStyle(color).frame(width: 20)
            Text(module.title)
            Spacer()
            Text(value(s)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            Graph(lines: [series(s)], color: color).frame(width: 54, height: 20)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func value(_ s: Snapshot) -> String {
        switch module {
        case .cpu: Format.percent(s.cpu.total)
        case .gpu: Format.percent(s.gpu?.usage ?? 0)
        case .memory: Format.percent(s.memory.fraction)
        case .network: "↓ " + Format.rate(s.network.down, bits: settings.bits)
        case .disk: Format.percent(s.disk.fraction)
        case .sensors: s.sensors.cpu.map { Format.temperature($0, fahrenheit: settings.fahrenheit) } ?? "–"
        case .battery: Format.percent(s.battery?.fraction ?? 0)
        }
    }

    private func series(_ s: Snapshot) -> [Double] {
        let key: Series = switch module {
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memory
        case .network: .down
        case .disk: .read
        case .sensors: .cpuTemp
        case .battery: .battery
        }
        return normalized(monitor.history[key] ?? [], key)
    }
}

struct DetailView: View {
    let module: Module
    @ObservedObject var monitor: Monitor
    let settings: Settings

    private var s: Snapshot { monitor.snapshot }
    private var color: Color { Color(nsColor: NSColor(hex: settings[module].color)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch module {
            case .cpu: cpu
            case .gpu: gpu
            case .memory: memory
            case .network: network
            case .disk: disk
            case .sensors: sensors
            case .battery: battery
            }
        }
        .font(.callout)
    }

    @ViewBuilder private var cpu: some View {
        graph(.cpu)
        row("User", Format.percent(s.cpu.user))
        row("System", Format.percent(s.cpu.system))
        ForEach(s.cpu.groups, id: \.name) { group in
            VStack(alignment: .leading, spacing: 4) {
                row(group.name + (group.name == "Cores" ? "" : " cores"),
                    Format.percent(group.usage.reduce(0, +) / Double(max(group.usage.count, 1))))
                HStack(spacing: 3) {
                    ForEach(group.usage.indices, id: \.self) { Meter(value: group.usage[$0], color: color, vertical: true).frame(height: 26) }
                }
                .accessibilityHidden(true)
            }
        }
        row("Load average", s.cpu.load.map { String(format: "%.2f", $0) }.joined(separator: "  "))
        row("Uptime", Format.uptime(uptime))
        processes(s.processes.sorted { $0.cpu > $1.cpu }) { String(format: "%.1f%%", $0.cpu) }
    }

    @ViewBuilder private var gpu: some View {
        graph(.gpu)
        row("Usage", Format.percent(s.gpu?.usage ?? 0))
        row("Memory in use", Format.size(s.gpu?.memory ?? 0))
    }

    @ViewBuilder private var memory: some View {
        graph(.memory)
        let m = s.memory
        row("Used", "\(Format.size(m.used)) of \(Format.size(m.total))")
        row("App", Format.size(m.app))
        row("Wired", Format.size(m.wired))
        row("Compressed", Format.size(m.compressed))
        row("Cached files", Format.size(m.cached))
        row("Swap used", Format.size(m.swap))
        HStack {
            Text("Pressure")
            Spacer()
            Circle().fill(m.pressure >= 4 ? .red : m.pressure >= 2 ? .yellow : .green).frame(width: 8, height: 8)
            Text(m.pressureName).foregroundStyle(.secondary)
        }
        processes(s.processes.sorted { $0.memory > $1.memory }) { Format.size($0.memory) }
    }

    @ViewBuilder private var network: some View {
        pairedGraph(.down, .up)
        row("Download", Format.rate(s.network.down, bits: settings.bits), dot: color)
        row("Upload", Format.rate(s.network.up, bits: settings.bits), dot: color.opacity(0.45))
        row("Received since startup", Format.capacity(s.network.totalDown))
        row("Sent since startup", Format.capacity(s.network.totalUp))
        row("Interface", s.network.interface.isEmpty ? "Not connected" : s.network.interface)
        if !s.network.address.isEmpty { row("Local IP", s.network.address).textSelection(.enabled) }
    }

    @ViewBuilder private var disk: some View {
        pairedGraph(.read, .write)
        row("Read", Format.rate(s.disk.read, bits: false), dot: color)
        row("Write", Format.rate(s.disk.write, bits: false), dot: color.opacity(0.45))
        ForEach(s.disk.volumes) { v in
            VStack(alignment: .leading, spacing: 4) {
                row(v.name, "\(Format.capacity(v.free)) free of \(Format.capacity(v.total))")
                Meter(value: v.fraction, color: color).frame(height: 6)
            }
        }
    }

    @ViewBuilder private var sensors: some View {
        graph(.cpuTemp)
        let t = s.sensors
        row("CPU (hottest core)", temperature(t.cpu))
        row("CPU (average)", temperature(t.cpuAverage))
        row("GPU", temperature(t.gpu))
        row("SSD", temperature(t.ssd))
        if let power = t.power { row("Total power", String(format: "%.1f W", power)) }
        ForEach(t.fans.indices, id: \.self) { i in
            let fan = t.fans[i]
            VStack(alignment: .leading, spacing: 4) {
                row(t.fans.count > 1 ? "Fan \(i + 1)" : "Fan", "\(Int(fan.rpm.rounded())) rpm")
                Meter(value: fan.max > fan.min ? (fan.rpm - fan.min) / (fan.max - fan.min) : 0, color: color).frame(height: 6)
            }
        }
    }

    @ViewBuilder private var battery: some View {
        graph(.battery)
        if let b = s.battery {
            row("Charge", Format.percent(b.fraction))
            row("Status", b.charging ? "Charging" : b.pluggedIn ? "Plugged in" : "On battery")
            if let m = b.minutes { row(b.charging ? "Until full" : "Remaining", Format.duration(minutes: m)) }
            if let h = b.health { row("Health", Format.percent(h)) }
            if let c = b.cycles { row("Cycles", "\(c)") }
        }
    }

    // MARK: Pieces

    private func graph(_ series: Series) -> some View {
        Graph(lines: [normalized(monitor.history[series] ?? [], series)], color: color).frame(height: 60)
    }

    private func pairedGraph(_ a: Series, _ b: Series) -> some View {
        let x = monitor.history[a] ?? [], y = monitor.history[b] ?? [], all = normalized(x + y, a)
        return Graph(lines: [Array(all.prefix(x.count)), Array(all.suffix(y.count))], color: color).frame(height: 60)
    }

    private func row(_ label: String, _ value: String, dot: Color? = nil) -> some View {
        HStack {
            if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
            Text(label).lineLimit(1)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func temperature(_ c: Double?) -> String { c.map { Format.temperature($0, fahrenheit: settings.fahrenheit) + (settings.fahrenheit ? "F" : "C") } ?? "Not available" }

    @ViewBuilder private func processes(_ sorted: [ProcessStats], value: @escaping (ProcessStats) -> String) -> some View {
        Divider()
        ForEach(sorted.prefix(5)) { p in
            HStack(spacing: 6) {
                Image(nsImage: NSRunningApplication(processIdentifier: p.id)?.icon ?? Self.genericIcon)
                    .resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                Text(p.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(value(p)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private static let genericIcon = NSWorkspace.shared.icon(for: .unixExecutable)

    /// Counts time asleep, unlike ProcessInfo.systemUptime.
    private var uptime: TimeInterval {
        var boot = timeval(), size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        return Date().timeIntervalSince1970 - Double(boot.tv_sec)
    }
}

/// Filled history chart, newest on the right. The second line is drawn fainter.
struct Graph: View {
    let lines: [[Double]]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(Monitor.historyLength - 1)
            for (i, values) in lines.enumerated().reversed() where values.count > 1 {
                let points = values.enumerated().map { n, v in
                    CGPoint(x: size.width - CGFloat(values.count - 1 - n) * step, y: size.height - 1 - v * (size.height - 3))
                }
                var line = Path()
                line.addLines(points)
                var fill = line
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: points[0].x, y: size.height))
                context.fill(fill, with: .color(color.opacity(i == 0 ? 0.28 : 0.12)))
                context.stroke(line, with: .color(color.opacity(i == 0 ? 1 : 0.45)), lineWidth: 1.5)
            }
        }
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
    }
}

struct Meter: View {
    let value: Double
    let color: Color
    var vertical = false

    var body: some View {
        GeometryReader { g in
            let v = min(max(value, 0), 1)
            ZStack(alignment: vertical ? .bottom : .leading) {
                Rectangle().fill(.quaternary)
                Rectangle().fill(color).frame(width: vertical ? nil : g.size.width * v, height: vertical ? g.size.height * v : nil)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .accessibilityHidden(true)
    }
}
