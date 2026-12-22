import Foundation

struct Snapshot {
    var cpu = CPUStats()
    var gpu: GPUStats?
    var memory = MemoryStats()
    var network = NetworkStats()
    var disk = DiskStats()
    var sensors = SensorStats()
    var battery: BatteryStats?
    var processes: [ProcessStats] = []
}

enum Series: Hashable { case cpu, gpu, memory, down, up, read, write, cpuTemp, gpuTemp, fan, power, battery }

/// Samples on a background queue and publishes on the main one. Only reads what is on screen.
final class Monitor: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    private(set) var history: [Series: [Double]] = [:]
    var onUpdate: (() -> Void)?
    static let historyLength = 90

    private let queue = DispatchQueue(label: "thump.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    // Touched only on `queue`.
    private let cpu = CPUReader(), network = NetworkReader(), disk = DiskReader(), sensors = SensorReader()
    private var modules: Set<Module> = []
    private var wantsProcesses = false
    private var metric: SensorMetric?

    /// `metric` limits sensor reads to what the menu bar needs; nil reads them all.
    func configure(modules: Set<Module>, processes: Bool, metric: SensorMetric?, interval: Double) {
        queue.async { [self] in
            let added = !modules.isSubset(of: self.modules) || (processes && !wantsProcesses) || metric != self.metric
            self.modules = modules
            wantsProcesses = processes
            self.metric = metric
            timer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: queue)
            // Usage is a difference between two samples, so take a baseline and follow up quickly.
            if added { sample() }
            t.schedule(deadline: .now() + (added ? 0.5 : interval), repeating: interval, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.sample() }
            t.resume()
            timer = t
        }
    }

    private func sample() {
        var s = Snapshot()
        if modules.contains(.cpu) { s.cpu = cpu.read() }
        if modules.contains(.gpu) { s.gpu = readGPU() }
        if modules.contains(.memory) { s.memory = readMemory() }
        if modules.contains(.network) { s.network = network.read() }
        if modules.contains(.disk) { s.disk = disk.read() }
        if modules.contains(.sensors) { s.sensors = sensors.read(metric) }
        if modules.contains(.battery) { s.battery = readBattery() }
        if wantsProcesses { s.processes = readProcesses() }
        let modules = modules
        DispatchQueue.main.async { [self] in
            record(s, modules)
            snapshot = s
            onUpdate?()
        }
    }

    func record(_ s: Snapshot, _ modules: Set<Module>) {
        func add(_ series: Series, _ v: Double?) {
            guard let v else { return }
            history[series, default: []].append(v)
            if history[series]!.count > Self.historyLength { history[series]!.removeFirst() }
        }
        if modules.contains(.cpu) { add(.cpu, s.cpu.total) }
        if modules.contains(.gpu) { add(.gpu, s.gpu?.usage) }
        if modules.contains(.memory) { add(.memory, s.memory.fraction) }
        if modules.contains(.network) { add(.down, s.network.down); add(.up, s.network.up) }
        if modules.contains(.disk) { add(.read, s.disk.read); add(.write, s.disk.write) }
        if modules.contains(.sensors) {
            add(.cpuTemp, s.sensors.cpu); add(.gpuTemp, s.sensors.gpu)
            add(.fan, s.sensors.fans.map(\.rpm).max()); add(.power, s.sensors.power)
        }
        if modules.contains(.battery) { add(.battery, s.battery?.fraction) }
    }

    /// For previews and tests.
    func load(_ s: Snapshot, history: [Series: [Double]]) {
        self.history = history
        snapshot = s
    }
}

/// Scales a series to 0...1 for drawing.
func normalized(_ values: [Double], _ series: Series, fanMax: Double = 0) -> [Double] {
    let range: ClosedRange<Double>
    switch series {
    case .cpu, .gpu, .memory, .battery: range = 0...1
    case .cpuTemp, .gpuTemp: range = 20...105
    case .fan: range = 0...max(fanMax, values.max() ?? 0, 1)
    case .power: range = 0...max((values.max() ?? 0) * 1.1, 20)
    // A floor keeps background chatter from looking like heavy traffic.
    case .down, .up, .read, .write: range = 0...max((values.max() ?? 0) * 1.1, 100_000)
    }
    return values.map { min(max(($0 - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1) }
}
