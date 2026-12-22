import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let preferences = Preferences()
    private let monitor = Monitor()
    /// Keyed by module, or "combined".
    private var items: [String: NSStatusItem] = [:]
    /// What each item last drew. macOS copies every redraw to every display, so skipping needless ones saves most of the work.
    private var drawn: [String: (contents: [MenuBarContent], colorful: Bool, colorText: Bool)] = [:]
    private var popover: NSPopover?
    private var popoverModules: [Module] = []
    private var settingsWindow: NSWindow?

    private static let combinedKey = "combined"

    func applicationDidFinishLaunching(_: Notification) {
        preferences.onChange = { [weak self] in self?.apply() }
        monitor.onUpdate = { [weak self] in self?.redraw() }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // No main menu in a menu bar app, so ⌘W needs handling here.
            guard let window = self?.settingsWindow, window.isKeyWindow, event.charactersIgnoringModifiers == "w",
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return event }
            window.performClose(nil)
            return nil
        }
        apply()
    }

    /// Opening the app again while it runs shows Settings.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Menu bar

    private func apply() {
        let settings = preferences.settings
        // With nothing enabled, one plain item stays so Settings is still reachable.
        let keys = settings.combined || settings.enabled.isEmpty ? [Self.combinedKey] : settings.enabled.map(\.rawValue)
        for (key, item) in items where !keys.contains(key) {
            NSStatusBar.system.removeStatusItem(item)
            items[key] = nil
            drawn[key] = nil
        }
        // New items appear to the left of existing ones.
        for key in keys.reversed() where items[key] == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "Thump." + key
            item.button?.target = self
            item.button?.action = #selector(clicked)
            item.button?.identifier = .init(key)
            items[key] = item
        }
        configureMonitor()
        redraw()
    }

    private func configureMonitor() {
        let showsProcesses = popover != nil && (popoverModules.contains(.cpu) || popoverModules.contains(.memory))
        monitor.configure(modules: Set(preferences.settings.enabled), processes: showsProcesses,
                          metric: popover != nil && popoverModules.contains(.sensors) ? nil : preferences.settings.sensorMetric,
                          interval: preferences.settings.interval)
    }

    private func redraw() {
        let settings = preferences.settings, enabled = settings.enabled
        func content(_ m: Module) -> MenuBarContent { MenuBarContent(m, monitor.snapshot, monitor.history, settings) }
        for (key, item) in items {
            let contents = key == Self.combinedKey ? enabled.map(content) : Module(rawValue: key).map { [content($0)] } ?? []
            if let last = drawn[key], last.contents == contents, last.colorful == settings.colorful, last.colorText == settings.colorText { continue }
            drawn[key] = (contents, settings.colorful, settings.colorText)
            let image = contents.isEmpty ? NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Thump")
                : MenuBarRenderer.image(contents, colorful: settings.colorful, colorText: settings.colorText)
            item.button?.image = image
            item.button?.setAccessibilityLabel(image?.accessibilityDescription)
        }
    }

    // MARK: Dropdown

    @objc private func clicked(_ button: NSStatusBarButton) {
        let modules = Module(rawValue: button.identifier?.rawValue ?? "").map { [$0] } ?? preferences.settings.enabled
        let wasOpen = popover != nil && popoverModules == modules
        popover?.close()
        if wasOpen { return }
        if modules.isEmpty { return showSettings() }

        let p = NSPopover()
        p.behavior = .transient
        p.animates = false
        p.delegate = self
        let actions = PopoverActions(settings: { [weak self] in self?.showSettings() }, close: { [weak p] in p?.close() })
        let host = NSHostingController(rootView: PopoverView(monitor: monitor, preferences: preferences, modules: modules, actions: actions))
        host.sizingOptions = .preferredContentSize
        p.contentViewController = host
        popover = p
        popoverModules = modules
        configureMonitor()
        NSApp.activate(ignoringOtherApps: true)
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        p.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        popover = nil
        configureMonitor()
    }

    // MARK: Settings

    private func showSettings() {
        popover?.close()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(preferences: preferences)))
            window.title = "Thump Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// Two launches at the same moment can both start, which would double every menu bar item. The lock is held until the process ends.
let instanceLock = open(NSTemporaryDirectory() + "local.thump.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o600)
if instanceLock < 0, errno == EWOULDBLOCK { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
