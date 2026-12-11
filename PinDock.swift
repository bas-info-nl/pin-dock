// PinDock — keeps the macOS Dock on one display.
//
// macOS moves the Dock to whichever display you push the pointer against the
// bottom edge of. PinDock installs an event tap and, on every display except
// the chosen one, stops the pointer a couple of pixels above the bottom edge,
// so the Dock never gets the "move here" gesture. Edges that border another
// display below are left alone so you can still move between stacked screens.
//
// Requires Accessibility permission (System Settings → Privacy & Security →
// Accessibility).

import Cocoa
import ServiceManagement

// MARK: - Event tap

private func tapCallback(proxy: CGEventTapProxy,
                         type: CGEventType,
                         event: CGEvent,
                         refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
    let pinner = Unmanaged<DockPinner>.fromOpaque(refcon).takeUnretainedValue()
    return pinner.handle(type: type, event: event)
}

final class DockPinner {
    var targetDisplay: CGDirectDisplayID
    var enabled = true

    /// How many pixels above the very last row the pointer is held on other displays.
    private let guardBand: CGFloat = 2
    /// Within this distance of a guarded bottom edge PinDock drives the cursor itself.
    private let confineZone: CGFloat = 60
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// True while the cursor is detached from the mouse and moved by PinDock.
    private var confined = false
    private var cursor = CGPoint.zero

    /// Source whose suppression interval governs the pause after a cursor warp.
    private let warpSource = CGEventSource(stateID: .combinedSessionState)

    init(target: CGDirectDisplayID) {
        targetDisplay = target
        // By default macOS ignores real mouse input for 0.25 s after every
        // CGWarpMouseCursorPosition. While confined we warp on every event, so
        // that pause would freeze the pointer. Turn it off.
        warpSource?.localEventsSuppressionInterval = 0
    }

    var isRunning: Bool { tap != nil }

    /// Creates the event tap. Returns false when Accessibility permission is missing.
    func start() -> Bool {
        if tap != nil { return true }

        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }

        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                             place: .headInsertEventTap,
                                             options: .defaultTap,
                                             eventsOfInterest: mask,
                                             callback: tapCallback,
                                             userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        runLoopSource = source
        return true
    }

    /// Gives the cursor back to the mouse. Safe to call at any time.
    func release() {
        guard confined else { return }
        confined = false
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS disables taps that are slow or interrupted; switch it back on.
        // Never leave the cursor detached while we might not see events.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            release()
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        guard enabled else {
            release()
            return Unmanaged.passUnretained(event)
        }

        if confined {
            moveConfined(event)
            return Unmanaged.passUnretained(event)
        }

        // Not confined: macOS moves the cursor. Take over once it comes near a
        // guarded edge, before it can reach the last row the Dock listens to.
        let point = event.location
        guard let display = Self.display(at: point),
              let limit = guardLimit(of: display, x: point.x),
              point.y > CGDisplayBounds(display).maxY - confineZone else {
            return Unmanaged.passUnretained(event)
        }

        confined = true
        cursor = CGPoint(x: point.x, y: min(point.y, limit))
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(cursor)
        event.location = cursor
        return Unmanaged.passUnretained(event)
    }

    /// Moves the detached cursor by the mouse delta, holding it above the edge.
    private func moveConfined(_ event: CGEvent) {
        let dx = event.getDoubleValueField(.mouseEventDeltaX)
        let dy = event.getDoubleValueField(.mouseEventDeltaY)
        var next = CGPoint(x: cursor.x + dx, y: cursor.y + dy)

        // Off every display (outer edge of the desktop): stay on the current one.
        if Self.display(at: next) == nil, let current = Self.display(at: cursor) {
            let b = CGDisplayBounds(current)
            next.x = min(max(next.x, b.minX), b.maxX - 1)
            next.y = min(max(next.y, b.minY), b.maxY - 1)
        }

        var stillConfined = false
        if let display = Self.display(at: next), let limit = guardLimit(of: display, x: next.x) {
            next.y = min(next.y, limit)
            stillConfined = next.y > CGDisplayBounds(display).maxY - confineZone
        }

        cursor = next
        CGWarpMouseCursorPosition(next)
        event.location = next
        if !stillConfined { release() }
    }

    /// The lowest y the cursor may reach on `display`, or nil when its bottom
    /// edge needs no guarding (the Dock's display, or another display below).
    private func guardLimit(of display: CGDirectDisplayID, x: CGFloat) -> CGFloat? {
        guard display != targetDisplay else { return nil }
        // Global coordinates have their origin top-left, so the bottom edge is maxY.
        let bounds = CGDisplayBounds(display)
        if Self.display(at: CGPoint(x: x, y: bounds.maxY + 1)) != nil { return nil }
        return bounds.maxY - 1 - guardBand
    }

    static func display(at point: CGPoint) -> CGDirectDisplayID? {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count > 0 else { return nil }
        return id
    }
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var pinner: DockPinner!
    private var retryTimer: Timer?
    private let defaults = UserDefaults.standard

    // UserDefaults keys. targetDisplay = -1 means "the built-in display".
    private let targetKey = "targetDisplay"
    private let enabledKey = "enabled"

    func applicationDidFinishLaunching(_ notification: Notification) {
        pinner = DockPinner(target: savedTarget())
        pinner.enabled = defaults.object(forKey: enabledKey) as? Bool ?? true

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "PinDock") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "Dock"
            }
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)

        startTap(prompt: true)
    }

    // MARK: Permission + tap

    private func startTap(prompt: Bool) {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if pinner.start() {
            retryTimer?.invalidate()
            retryTimer = nil
            return
        }
        // Not trusted yet: keep trying quietly until the user grants access.
        if retryTimer == nil {
            retryTimer = Timer.scheduledTimer(timeInterval: 2,
                                              target: self,
                                              selector: #selector(retryTap),
                                              userInfo: nil,
                                              repeats: true)
        }
    }

    @objc private func retryTap() {
        startTap(prompt: false)
    }

    // MARK: Displays

    private func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    private func savedTarget() -> CGDirectDisplayID {
        let ids = activeDisplays()
        let saved = defaults.object(forKey: targetKey) as? Int ?? -1
        if saved != -1, let id = ids.first(where: { Int($0) == saved }) {
            return id
        }
        return ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) ?? CGMainDisplayID()
    }

    private func name(for id: CGDirectDisplayID) -> String {
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               number.uint32Value == id {
                return screen.localizedName
            }
        }
        return CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)"
    }

    @objc private func screensChanged() {
        pinner.release()
        pinner.targetDisplay = savedTarget()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !pinner.isRunning {
            let warning = NSMenuItem(title: "Grant Accessibility Access…",
                                     action: #selector(openAccessibility),
                                     keyEquivalent: "")
            warning.target = self
            menu.addItem(warning)
            menu.addItem(.separator())
        }

        let toggle = NSMenuItem(title: "Pin Dock", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        toggle.state = pinner.enabled ? .on : .off
        menu.addItem(toggle)

        menu.addItem(.separator())
        let header = NSMenuItem(title: "Keep Dock on:", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        for id in activeDisplays() {
            let item = NSMenuItem(title: name(for: id), action: #selector(chooseDisplay(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(id)
            item.state = (id == pinner.targetDisplay) ? .on : .off
            item.indentationLevel = 1
            menu.addItem(item)
        }

        menu.addItem(.separator())
        if #available(macOS 13.0, *) {
            let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
            login.target = self
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(NSMenuItem(title: "Quit PinDock",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
    }

    func applicationWillTerminate(_ notification: Notification) {
        pinner.release()
    }

    @objc private func toggleEnabled() {
        pinner.release()
        pinner.enabled.toggle()
        defaults.set(pinner.enabled, forKey: enabledKey)
    }

    @objc private func chooseDisplay(_ sender: NSMenuItem) {
        let id = CGDirectDisplayID(sender.tag)
        pinner.release()
        pinner.targetDisplay = id
        defaults.set(CGDisplayIsBuiltin(id) != 0 ? -1 : Int(id), forKey: targetKey)
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @available(macOS 13.0, *)
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
