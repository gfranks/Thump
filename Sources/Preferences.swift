import AppKit
import SwiftUI

enum Module: String, CaseIterable, Codable, Identifiable {
    case cpu, gpu, memory, network, disk, sensors, battery
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .network: "Network"
        case .disk: "Disk"
        case .sensors: "Sensors"
        case .battery: "Battery"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.3.layers.3d"
        case .memory: "memorychip"
        case .network: "arrow.up.arrow.down"
        case .disk: "internaldrive"
        case .sensors: "thermometer.medium"
        case .battery: "battery.75percent"
        }
    }

    /// Letters stacked beside the menu bar value.
    var tag: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .disk: "SSD"
        case .battery: "BAT"
        case .network, .sensors: ""
        }
    }

    var styles: [MenuStyle] {
        switch self {
        case .network, .sensors: [.value, .graph, .graphAndValue]
        default: MenuStyle.allCases
        }
    }

    static let available = allCases.filter { $0 != .battery || readBattery() != nil }
}

enum MenuStyle: String, CaseIterable, Codable {
    case value, graph, graphAndValue, bar, barAndValue

    var title: String {
        switch self {
        case .value: "Value"
        case .graph: "Graph"
        case .graphAndValue: "Graph + value"
        case .bar: "Bar"
        case .barAndValue: "Bar + value"
        }
    }
    var hasValue: Bool { self == .value || self == .graphAndValue || self == .barAndValue }
    var hasGraph: Bool { self == .graph || self == .graphAndValue }
    var hasBar: Bool { self == .bar || self == .barAndValue }
}

enum SensorMetric: String, CaseIterable, Codable {
    case cpu, gpu, fan, power
    var title: String {
        switch self {
        case .cpu: "CPU temperature"
        case .gpu: "GPU temperature"
        case .fan: "Fan speed"
        case .power: "Total power"
        }
    }
}

struct ModuleSettings: Codable, Equatable {
    var enabled: Bool
    var style: MenuStyle
    var color: Int
}

struct Settings: Codable, Equatable {
    var modules: [Module: ModuleSettings] = [
        .cpu: .init(enabled: true, style: .graphAndValue, color: 0x3B9EFF),
        .gpu: .init(enabled: false, style: .graphAndValue, color: 0xB06CFF),
        .memory: .init(enabled: true, style: .barAndValue, color: 0x34C77B),
        .network: .init(enabled: true, style: .value, color: 0xFF7A59),
        .disk: .init(enabled: false, style: .value, color: 0xF5B83D),
        .sensors: .init(enabled: true, style: .value, color: 0xFF5C8A),
        .battery: .init(enabled: true, style: .value, color: 0x5BD15B),
    ]
    var combined = false
    var colorful = false
    /// Also color text and labels. Only applies when `colorful` is on.
    var colorText = false
    var labels = true
    var interval = 2.0
    var fahrenheit = false
    var bits = false
    var sensorMetric = SensorMetric.cpu

    subscript(_ m: Module) -> ModuleSettings {
        get { modules[m] ?? Settings().modules[m]! }
        set { modules[m] = newValue }
    }

    var enabled: [Module] { Module.available.filter { self[$0].enabled } }
}

extension Settings {
    /// Falls back per field, so settings saved by an older version survive new options being added.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        func load<T: Decodable>(_ value: inout T, _ key: CodingKeys) { value = (try? c.decodeIfPresent(T.self, forKey: key)) ?? value }
        load(&modules, .modules)
        load(&combined, .combined)
        load(&colorful, .colorful)
        load(&colorText, .colorText)
        load(&labels, .labels)
        load(&interval, .interval)
        load(&fahrenheit, .fahrenheit)
        load(&bits, .bits)
        load(&sensorMetric, .sensorMetric)
    }
}

final class Preferences: ObservableObject {
    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: "settings") }
            onChange?()
        }
    }
    var onChange: (() -> Void)?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = defaults.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    var hex: Int {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}

// MARK: - Formatting

enum Format {
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    static func size(_ bytes: Double) -> String { scaled(bytes, step: 1024, units: ["B", "KB", "MB", "GB", "TB"]) }
    /// Drives are sold and shown in Finder in powers of 1000.
    static func capacity(_ bytes: Double) -> String { scaled(bytes, step: 1000, units: ["B", "KB", "MB", "GB", "TB"]) }

    static func rate(_ bytes: Double, bits: Bool) -> String {
        bits ? scaled(bytes * 8, step: 1000, units: ["b/s", "Kb/s", "Mb/s", "Gb/s"], smallest: 1)
            : scaled(bytes, step: 1000, units: ["B/s", "KB/s", "MB/s", "GB/s"], smallest: 1)
    }

    static func temperature(_ c: Double, fahrenheit: Bool) -> String { "\(Int((fahrenheit ? c * 9 / 5 + 32 : c).rounded()))°" }

    static func duration(minutes: Int) -> String { "\(minutes / 60):" + String(format: "%02d", minutes % 60) }

    static func uptime(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        return m >= 1440 ? "\(m / 1440)d \(m / 60 % 24)h" : "\(m / 60)h \(m % 60)m"
    }

    private static func scaled(_ value: Double, step: Double, units: [String], smallest: Int = 0) -> String {
        var v = value, unit = 0
        while unit < units.count - 1, unit < smallest || v >= step * 0.9995 { v /= step; unit += 1 }
        let digits = unit <= 1 || v >= 99.95 ? 0 : 1
        return String(format: "%.\(digits)f %@", v, units[unit])
    }
}
