import AppKit
import SwiftUI

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: Any = "") {
    print(ok ? "ok   " : "FAIL ", name, detail)
    if !ok { failures += 1 }
}
func shell(_ command: String) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", command]
    p.standardOutput = pipe
    try! p.run()
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func close(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance * max(abs(b), 1) }

// Formatting
check("percent", Format.percent(0.426) == "43%")
check("rates", Format.rate(0, bits: false) == "0 KB/s" && Format.rate(1_250_000, bits: false) == "1.2 MB/s"
    && Format.rate(1_250_000, bits: true) == "10.0 Mb/s" && Format.rate(999_900, bits: false) == "1.0 MB/s",
    [Format.rate(0, bits: false), Format.rate(1_250_000, bits: false), Format.rate(1_250_000, bits: true), Format.rate(999_900, bits: false)])
check("sizes", Format.size(68_719_476_736) == "64.0 GB", Format.size(68_719_476_736))
check("temperature", Format.temperature(50, fahrenheit: true) == "122°")

// Settings
let suite = "local.thump.tests", defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
let preferences = Preferences(defaults: defaults)
preferences.settings.combined = true
preferences.settings[.gpu].enabled = true
preferences.settings[.cpu].color = 0x123456
check("settings survive relaunch", Preferences(defaults: defaults).settings == preferences.settings)
var old = try! JSONSerialization.jsonObject(with: defaults.data(forKey: "settings")!) as! [String: Any]
old["colorText"] = nil
defaults.set(try! JSONSerialization.data(withJSONObject: old), forKey: "settings")
check("settings from version 1.0 still load", Preferences(defaults: defaults).settings == preferences.settings)
defaults.removePersistentDomain(forName: suite)
check("color round trip", NSColor(hex: 0x3B9EFF).hex == 0x3B9EFF)

// Readings against system tools
let memory = readMemory()
check("memory total", memory.total == Double(shell("sysctl -n hw.memsize"))!)
check("memory adds up", memory.used > 0 && memory.used + memory.cached <= memory.total, Format.size(memory.used))

let en = shell("netstat -ibn | awk '$1 ~ /^en/ && $3 ~ /Link/ {d+=$(NF-4); u+=$(NF-1)} END {printf \"%.0f %.0f\", d, u}'").split(separator: " ").compactMap { Double($0) }
let counters = NetworkReader.counters()
check("network counters match netstat", close(counters.down, en[0], 0.01) && close(counters.up, en[1], 0.01), [counters.down, en[0]])

let disk = DiskReader()
let volume = disk.read().volumes.first
check("startup disk size matches df", volume.map { close($0.total, Double(shell("df -k / | awk 'NR==2 {print $2}'"))! * 1024, 0.01) } ?? false, volume?.name ?? "none")

let cpu = CPUReader()
_ = cpu.read()
Thread.sleep(forTimeInterval: 1)
let idle = cpu.read()
let stop = Date().addingTimeInterval(1.5), cores = ProcessInfo.processInfo.activeProcessorCount
DispatchQueue.concurrentPerform(iterations: cores) { _ in while Date() < stop {} }
let busy = cpu.read()
check("cpu usage rises under load", busy.total > 0.8 && busy.total <= 1 && busy.total > idle.total, [Format.percent(idle.total), Format.percent(busy.total)])
check("every core listed", busy.groups.reduce(0) { $0 + $1.usage.count } == cores, busy.groups.map { "\($0.name) \($0.usage.count)" })

let sensorReader = SensorReader(), sensors = sensorReader.read()
check("temperatures plausible", [sensors.cpu, sensors.gpu, sensors.ssd].allSatisfy { ($0 ?? 0) > 10 && ($0 ?? 0) < 115 }, [sensors.cpu, sensors.gpu, sensors.ssd].map { Int($0 ?? -1) })
check("power and fans", (sensors.power ?? 0) > 0, ["\(Int(sensors.power ?? -1)) W"] + sensors.fans.map { "\(Int($0.rpm)) rpm" })
check("gpu usage", (0...1).contains(readGPU()?.usage ?? -1), Format.percent(readGPU()?.usage ?? -1))
let processes = readProcesses()
check("processes include root's", processes.count > 50 && processes.contains { $0.name == "launchd" }, processes.count)

let start = Date()
for _ in 0..<20 { _ = sensorReader.read(.cpu); _ = cpu.read(); _ = readGPU(); _ = readMemory(); _ = disk.read() }
print("one sample takes \(Int(Date().timeIntervalSince(start) / 20 * 1000)) ms")

// Screenshots
if CommandLine.arguments.count > 1 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    NSApplication.shared.setActivationPolicy(.accessory)
    let monitor = Monitor()
    var snapshot = Snapshot()
    snapshot.cpu = busy; snapshot.gpu = readGPU(); snapshot.memory = memory; snapshot.sensors = sensors; snapshot.processes = processes
    snapshot.disk = disk.read(); snapshot.network = NetworkReader().read()
    snapshot.network.down = 12_400_000; snapshot.network.up = 860_000
    func wave(_ a: Double, _ b: Double) -> [Double] { (0..<90).map { a + b * (sin(Double($0) / 7) + sin(Double($0) / 2.3) * 0.5) } }
    monitor.load(snapshot, history: [.cpu: wave(0.4, 0.2), .gpu: wave(0.3, 0.15), .memory: wave(0.55, 0.02), .down: wave(6e6, 3e6), .up: wave(2e6, 1e6),
                                     .read: wave(4e7, 2e7), .write: wave(2e7, 1e7), .cpuTemp: wave(55, 10), .gpuTemp: wave(45, 5), .power: wave(60, 20), .fan: wave(1200, 100)])
    let p = Preferences(defaults: defaults)

    func save<V: View>(_ view: V, _ name: String, dark: Bool) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
    }
    let details: [Module] = [.cpu, .memory, .network, .disk, .sensors, .gpu]
    save(HStack(alignment: .top, spacing: 12) {
        ForEach(details) { PopoverView(monitor: monitor, preferences: p, modules: [$0]) }
        PopoverView(monitor: monitor, preferences: p, modules: details)
    }, "dropdowns", dark: true)
    save(SettingsView(preferences: p), "settings", dark: false)

    func strip(_ edit: (inout Settings) -> Void) -> some View {
        var s = Settings()
        edit(&s)
        let image = MenuBarRenderer.image(details.map { MenuBarContent($0, snapshot, monitor.history, s) }, colorful: s.colorful, colorText: s.colorText)
        return Image(nsImage: image).foregroundStyle(.primary).padding(6)
    }
    save(VStack(alignment: .leading) {
        strip { _ in }
        strip { $0.colorful = true; $0.colorText = true }
        strip { $0.colorful = true; for m in details { $0[m].style = .graphAndValue } }
        strip { $0.colorful = true; $0.labels = false; for m in details { $0[m].style = m.styles.last! } }
    }, "menubar", dark: true)
    save(strip { $0.colorful = true; $0.colorText = true }, "menubar-light", dark: false)
    defaults.removePersistentDomain(forName: suite)
}
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
