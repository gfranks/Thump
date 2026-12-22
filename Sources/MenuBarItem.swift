import AppKit

/// What one module shows in the menu bar, independent of how it is drawn.
struct MenuBarContent: Equatable {
    var tag = ""
    var lines: [String] = []
    /// Widest text the lines can take, so items don't shuffle as numbers change.
    var template = ""
    var graphs: [[Double]] = []
    var bar: Double?
    var color = NSColor.controlAccentColor
    var spoken = ""

    init(_ module: Module, _ s: Snapshot, _ history: [Series: [Double]], _ settings: Settings) {
        let config = settings[module]
        let style = module.styles.contains(config.style) ? config.style : .value
        color = NSColor(hex: config.color)
        tag = settings.labels ? module.tag : ""

        func series(_ list: Series...) -> [[Double]] {
            // Paired series (down/up, read/write) share one scale.
            let raw = list.map { history[$0] ?? [] }
            let fanMax = s.sensors.fans.map(\.max).max() ?? 0
            let all = normalized(raw.flatMap { $0 }, list[0], fanMax: fanMax)
            var start = 0
            return raw.map { r in defer { start += r.count }; return Array(all[start..<start + r.count]) }
        }

        var fraction: Double?
        switch module {
        case .cpu: fraction = s.cpu.total; graphs = series(.cpu)
        case .gpu: fraction = s.gpu?.usage ?? 0; graphs = series(.gpu)
        case .memory: fraction = s.memory.fraction; graphs = series(.memory)
        case .disk: fraction = s.disk.fraction; graphs = series(.read, .write)
        case .battery: fraction = s.battery?.fraction ?? 0; graphs = series(.battery)
        case .network:
            lines = ["↑ " + Format.rate(s.network.up, bits: settings.bits), "↓ " + Format.rate(s.network.down, bits: settings.bits)]
            template = "↓ 88.8 MB/s"
            graphs = series(.down, .up)
        case .sensors:
            switch settings.sensorMetric {
            case .cpu, .gpu:
                let c = settings.sensorMetric == .cpu ? s.sensors.cpu : s.sensors.gpu
                lines = [c.map { Format.temperature($0, fahrenheit: settings.fahrenheit) } ?? "–"]
                template = settings.fahrenheit ? "188°" : "88°"
                graphs = series(settings.sensorMetric == .cpu ? .cpuTemp : .gpuTemp)
            case .fan:
                lines = [s.sensors.fans.map(\.rpm).max().map { "\(Int($0)) rpm" } ?? "–"]
                template = "8888 rpm"
                graphs = series(.fan)
            case .power:
                lines = [s.sensors.power.map { "\(Int($0.rounded())) W" } ?? "–"]
                template = "188 W"
                graphs = series(.power)
            }
        }
        if let fraction {
            lines = [Format.percent(fraction)]
            template = "88%"
            bar = fraction
        }
        spoken = module.title + " " + lines.joined(separator: " ")
        if !style.hasValue { lines = [] }
        if !style.hasGraph { graphs = [] }
        if !style.hasBar { bar = nil }
        // Match what a pixel can show, so changes too small to see don't cause a redraw.
        graphs = graphs.map { $0.suffix(Int(MenuBarRenderer.graphWidth)).map { ($0 * 30).rounded() / 30 } }
        bar = bar.map { ($0 * 30).rounded() / 30 }
    }
}

enum MenuBarRenderer {
    private static let height: CGFloat = 18, gap: CGFloat = 3, moduleGap: CGFloat = 9
    static let graphWidth: CGFloat = 30
    private static let barWidth: CGFloat = 6, tagWidth: CGFloat = 5

    static func image(_ items: [MenuBarContent], colorful: Bool, colorText: Bool) -> NSImage {
        let width = items.map(width).reduce(0, +) + moduleGap * CGFloat(max(items.count - 1, 0))
        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for item in items {
                draw(item, at: x, colorful: colorful, colorText: colorText)
                x += Self.width(item) + moduleGap
            }
            return true
        }
        // Templates let macOS pick black or white to suit the wallpaper.
        image.isTemplate = !colorful
        image.accessibilityDescription = items.map(\.spoken).joined(separator: ", ")
        return image
    }

    private static func font(_ item: MenuBarContent) -> NSFont {
        item.lines.count > 1 ? .monospacedDigitSystemFont(ofSize: 9, weight: .medium) : .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    }

    private static func textWidth(_ item: MenuBarContent) -> CGFloat {
        guard !item.lines.isEmpty else { return 0 }
        return ceil((item.lines + [item.template]).map { ($0 as NSString).size(withAttributes: [.font: font(item)]).width }.max()!)
    }

    private static func width(_ item: MenuBarContent) -> CGFloat {
        let parts = [item.tag.isEmpty ? 0 : tagWidth, item.bar == nil ? 0 : barWidth, item.graphs.isEmpty ? 0 : graphWidth, textWidth(item)].filter { $0 > 0 }
        return parts.reduce(0, +) + gap * CGFloat(max(parts.count - 1, 0))
    }

    private static func draw(_ item: MenuBarContent, at start: CGFloat, colorful: Bool, colorText: Bool) {
        let ink = colorful ? NSColor.labelColor : .black, accent = colorful ? item.color : .black
        let text = colorText ? accent : ink
        var x = start

        if !item.tag.isEmpty {
            let font = NSFont.systemFont(ofSize: 6, weight: .bold)
            for (i, letter) in item.tag.enumerated() {
                let s = String(letter) as NSString, w = s.size(withAttributes: [.font: font]).width
                s.draw(at: NSPoint(x: x + (tagWidth - w) / 2, y: 10.4 - CGFloat(i) * 5.4), withAttributes: [.font: font, .foregroundColor: text])
            }
            x += tagWidth + gap
        }
        if let bar = item.bar {
            let frame = NSRect(x: x, y: 1.5, width: barWidth, height: 15), clip = NSBezierPath(roundedRect: frame, xRadius: 2, yRadius: 2)
            ink.withAlphaComponent(0.25).setFill()
            clip.fill()
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            accent.setFill()
            NSRect(x: x, y: frame.minY, width: barWidth, height: max(frame.height * min(bar, 1), 1)).fill()
            NSGraphicsContext.restoreGraphicsState()
            x += barWidth + gap
        }
        if !item.graphs.isEmpty {
            let frame = NSRect(x: x, y: 1.5, width: graphWidth, height: 15), clip = NSBezierPath(roundedRect: frame, xRadius: 2.5, yRadius: 2.5)
            ink.withAlphaComponent(0.14).setFill()
            clip.fill()
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            for (i, values) in item.graphs.enumerated() {
                accent.withAlphaComponent(i == 0 ? 1 : 0.5).setFill()
                let recent = values.suffix(Int(graphWidth))
                for (n, v) in recent.enumerated() {
                    NSRect(x: frame.maxX - CGFloat(recent.count - n), y: frame.minY, width: 1, height: max(v * frame.height, 0.5)).fill()
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            x += graphWidth + gap
        }
        let font = font(item), width = textWidth(item)
        for (i, line) in item.lines.enumerated() {
            let s = line as NSString, size = s.size(withAttributes: [.font: font])
            let y = item.lines.count > 1 ? (i == 0 ? 8 : -1.5) : (height - size.height) / 2
            s.draw(at: NSPoint(x: x + width - size.width, y: y), withAttributes: [.font: font, .foregroundColor: text])
        }
    }
}
