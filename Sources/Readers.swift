import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

// MARK: - CPU

struct CPUStats {
    struct CoreGroup { let name: String; let usage: [Double] }
    var user = 0.0, system = 0.0
    var groups: [CoreGroup] = []
    var load: [Double] = [0, 0, 0]
    var total: Double { user + system }
}

final class CPUReader {
    private var previous: [[UInt32]] = []
    /// Core clusters in logical CPU order: macOS numbers the slowest cluster first.
    private let clusters: [(name: String, count: Int)] = (0..<max(sysctlInt("hw.nperflevels") ?? 1, 1)).reversed().map {
        (sysctlString("hw.perflevel\($0).name") ?? "Cores", sysctlInt("hw.perflevel\($0).logicalcpu") ?? 0)
    }

    func read() -> CPUStats {
        var stats = CPUStats()
        getloadavg(&stats.load, 3)
        var count: natural_t = 0, size: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return stats }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride)) }

        let states = Int(CPU_STATE_MAX)
        let ticks = (0..<Int(count)).map { cpu in (0..<states).map { UInt32(bitPattern: info[cpu * states + $0]) } }
        defer { previous = ticks }
        guard previous.count == ticks.count else { return stats }

        var user = 0.0, system = 0.0, all = 0.0
        let usage = zip(ticks, previous).map { now, old -> Double in
            let d = zip(now, old).map { Double($0 &- $1) }
            let u = d[Int(CPU_STATE_USER)] + d[Int(CPU_STATE_NICE)], s = d[Int(CPU_STATE_SYSTEM)]
            let sum = u + s + d[Int(CPU_STATE_IDLE)]
            user += u; system += s; all += sum
            return sum > 0 ? (u + s) / sum : 0
        }
        if all > 0 { stats.user = user / all; stats.system = system / all }

        var start = 0
        if clusters.reduce(0, { $0 + $1.count }) == usage.count {
            for c in clusters {
                stats.groups.insert(.init(name: c.name, usage: Array(usage[start..<start + c.count])), at: 0)
                start += c.count
            }
        } else {
            stats.groups = [.init(name: "Cores", usage: usage)]
        }
        return stats
    }
}

// MARK: - GPU

struct GPUStats { var usage = 0.0, memory = 0.0 }

func readGPU() -> GPUStats? {
    var result: GPUStats?
    forEachService("IOAccelerator") { service in
        guard let p = property(service, "PerformanceStatistics") as? [String: Any],
              let usage = p["Device Utilization %"] as? Double else { return }
        result = GPUStats(usage: max(result?.usage ?? 0, usage / 100),
                          memory: (result?.memory ?? 0) + (p["In use system memory"] as? Double ?? 0))
    }
    return result
}

// MARK: - Memory

struct MemoryStats {
    var total = 0.0, app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0, swap = 0.0
    var pressure = 1
    var used: Double { app + wired + compressed }
    var fraction: Double { total > 0 ? used / total : 0 }
    var pressureName: String { pressure >= 4 ? "Critical" : pressure >= 2 ? "Warning" : "Normal" }
}

/// Uses Activity Monitor's definition of used memory.
func readMemory() -> MemoryStats {
    var m = MemoryStats()
    m.total = Double(ProcessInfo.processInfo.physicalMemory)
    var vm = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    let ok = withUnsafeMutablePointer(to: &vm) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    if ok == KERN_SUCCESS {
        let page = Double(vm_kernel_page_size)
        m.app = max(Double(vm.internal_page_count) - Double(vm.purgeable_count), 0) * page
        m.wired = Double(vm.wire_count) * page
        m.compressed = Double(vm.compressor_page_count) * page
        m.cached = (Double(vm.external_page_count) + Double(vm.purgeable_count)) * page
    }
    var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { m.swap = Double(swap.xsu_used) }
    m.pressure = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
    return m
}

// MARK: - Network

struct NetworkStats {
    var down = 0.0, up = 0.0
    var totalDown = 0.0, totalUp = 0.0
    var interface = "", address = ""
}

final class NetworkReader {
    private var previous: (down: Double, up: Double, time: TimeInterval)?

    func read() -> NetworkStats {
        var s = NetworkStats()
        (s.totalDown, s.totalUp) = Self.counters()
        let now = ProcessInfo.processInfo.systemUptime
        if let p = previous, now > p.time {
            s.down = max(s.totalDown - p.down, 0) / (now - p.time)
            s.up = max(s.totalUp - p.up, 0) / (now - p.time)
        }
        previous = (s.totalDown, s.totalUp, now)

        if let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let name = global["PrimaryInterface"] as? String {
            s.interface = name
            let ipv4 = SCDynamicStoreCopyValue(nil, "State:/Network/Interface/\(name)/IPv4" as CFString) as? [String: Any]
            s.address = (ipv4?["Addresses"] as? [String])?.first ?? ""
        }
        return s
    }

    /// Bytes since boot over physical interfaces. VPN tunnels run over these, so counting both would double up.
    /// getifaddrs and NET_RT_IFLIST2 would be simpler, but macOS cuts their counters off at 4 GB.
    static func counters() -> (down: Double, up: Double) {
        guard let list = if_nameindex() else { return (0, 0) }
        defer { if_freenameindex(list) }
        var down = 0.0, up = 0.0, entry = list
        while entry.pointee.if_index != 0, let name = entry.pointee.if_name {
            defer { entry += 1 }
            guard String(cString: name).hasPrefix("en") else { continue }
            var mib = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(entry.pointee.if_index), IFDATA_GENERAL]
            var data = ifmibdata(), size = MemoryLayout<ifmibdata>.size
            guard sysctl(&mib, 6, &data, &size, nil, 0) == 0 else { continue }
            down += Double(data.ifmd_data.ifi_ibytes)
            up += Double(data.ifmd_data.ifi_obytes)
        }
        return (down, up)
    }
}

// MARK: - Disk

struct DiskStats {
    struct Volume: Identifiable {
        let id: String, name: String
        let total: Double, free: Double
        var fraction: Double { total > 0 ? (total - free) / total : 0 }
    }
    var volumes: [Volume] = []
    var read = 0.0, write = 0.0
    var fraction: Double { volumes.first?.fraction ?? 0 }
}

final class DiskReader {
    private var previous: (read: Double, write: Double, time: TimeInterval)?
    private var volumes: [DiskStats.Volume] = []
    private var volumesRead = -Double.infinity

    func read() -> DiskStats {
        var s = DiskStats()
        var read = 0.0, write = 0.0
        forEachService("IOBlockStorageDriver") { service in
            guard let p = property(service, "Statistics") as? [String: Any] else { return }
            read += p["Bytes (Read)"] as? Double ?? 0
            write += p["Bytes (Write)"] as? Double ?? 0
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let p = previous, now > p.time {
            s.read = max(read - p.read, 0) / (now - p.time)
            s.write = max(write - p.write, 0) / (now - p.time)
        }
        previous = (read, write, now)

        // Free space changes slowly and is comparatively expensive to ask for.
        if now - volumesRead > 30 {
            volumes = Self.mounted()
            volumesRead = now
        }
        s.volumes = volumes
        return s
    }

    private static func mounted() -> [DiskStats.Volume] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeIsBrowsableKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: keys), v.volumeIsBrowsable == true, v.volumeIsLocal == true,
                  let total = v.volumeTotalCapacity, total > 0 else { return nil }
            // "Important usage" matches Finder but reads 0 on non-APFS volumes.
            let important = Double(v.volumeAvailableCapacityForImportantUsage ?? 0)
            return .init(id: url.path, name: v.volumeName ?? url.lastPathComponent, total: Double(total),
                         free: important > 0 ? important : Double(v.volumeAvailableCapacity ?? 0))
        }.sorted { $0.id.count < $1.id.count }
    }
}

// MARK: - Sensors

struct SensorStats {
    struct Fan { let rpm: Double, min: Double, max: Double }
    var cpu: Double?, cpuAverage: Double?, gpu: Double?, ssd: Double?
    var power: Double?
    var fans: [Fan] = []
}

final class SensorReader {
    /// SMC names differ between chips, so find what this Mac has by prefix.
    private lazy var keys: [String] = (0..<smcKeyCount()).compactMap { index in
        var name = [CChar](repeating: 0, count: 5)
        return smcKeyAtIndex(index, &name) ? String(cString: name) : nil
    }
    private lazy var cpuKeys = keys.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
    private lazy var gpuKeys = keys.filter { $0.hasPrefix("Tg") }
    private lazy var ssdKeys = keys.filter { $0.hasPrefix("TH0") }

    /// Each key takes about 0.1 ms, so outside the dropdown only the CPU (for its graph) and the menu bar's metric are read.
    func read(_ metric: SensorMetric? = nil) -> SensorStats {
        func wants(_ m: SensorMetric) -> Bool { metric == nil || metric == m }
        var s = SensorStats()
        let cpu = temperatures(cpuKeys)
        if !cpu.isEmpty { s.cpu = cpu.max(); s.cpuAverage = cpu.reduce(0, +) / Double(cpu.count) }
        if wants(.gpu) { s.gpu = temperatures(gpuKeys).max() }
        if metric == nil { s.ssd = temperatures(ssdKeys).max() }
        if wants(.power) { s.power = value("PSTR").flatMap { $0 > 0 ? $0 : nil } }
        if wants(.fan) { s.fans = (0..<Int(value("FNum") ?? 0)).compactMap { i in
            value("F\(i)Ac").map { .init(rpm: $0, min: value("F\(i)Mn") ?? 0, max: value("F\(i)Mx") ?? 0) }
        } }
        return s
    }

    /// Powered-down sensors report zero or nonsense.
    private func temperatures(_ keys: [String]) -> [Double] { keys.compactMap(value).filter { $0 > 5 && $0 < 130 } }

    private func value(_ key: String) -> Double? {
        var v = 0.0
        return smcRead(key, &v) ? v : nil
    }
}

// MARK: - Battery

struct BatteryStats {
    var fraction = 0.0
    var charging = false, pluggedIn = false
    var minutes: Int?
    var cycles: Int?, health: Double?
}

/// Nil on Macs without a battery.
func readBattery() -> BatteryStats? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for source in list {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let current = d[kIOPSCurrentCapacityKey] as? Double, let max = d[kIOPSMaxCapacityKey] as? Double, max > 0 else { continue }
        var b = BatteryStats(fraction: current / max)
        b.charging = d[kIOPSIsChargingKey] as? Bool ?? false
        b.pluggedIn = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let minutes = d[b.charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
        b.minutes = minutes > 0 ? minutes : nil
        forEachService("AppleSmartBattery") { service in
            b.cycles = property(service, "CycleCount") as? Int
            if let full = property(service, "AppleRawMaxCapacity") as? Double, let design = property(service, "DesignCapacity") as? Double, design > 0 {
                b.health = min(full / design, 1)
            }
        }
        return b
    }
    return nil
}

// MARK: - Processes

struct ProcessStats: Identifiable {
    let id: pid_t
    let name: String
    /// Percent of one core, as in Activity Monitor.
    let cpu: Double
    let memory: Double
}

/// Goes through `ps` because only it may read other users' processes without a password.
func readProcesses() -> [ProcessStats] {
    let ps = Process(), pipe = Pipe()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
    ps.environment = ["LC_ALL": "C"]
    ps.standardOutput = pipe
    ps.standardError = FileHandle.nullDevice
    guard (try? ps.run()) != nil else { return [] }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    ps.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
        let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard f.count == 4, let pid = pid_t(f[0]), pid != ps.processIdentifier, let cpu = Double(f[1]), let rss = Double(f[2]) else { return nil }
        return ProcessStats(id: pid, name: f[3].trimmingCharacters(in: .whitespaces), cpu: cpu, memory: footprint(pid) ?? rss * 1024)
    }
}

/// The figure Activity Monitor shows. Only available for the user's own processes.
private func footprint(_ pid: pid_t) -> Double? {
    var info = rusage_info_v2()
    let ok = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
    }
    return ok == 0 ? Double(info.ri_phys_footprint) : nil
}

// MARK: - Helpers

func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0, size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    return sysctlbyname(name, &buffer, &size, nil, 0) == 0 ? String(cString: buffer) : nil
}

private func forEachService(_ name: String, _ body: (io_service_t) -> Void) {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(iterator) }
    while case let service = IOIteratorNext(iterator), service != 0 {
        body(service)
        IOObjectRelease(service)
    }
}

private func property(_ service: io_service_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}
