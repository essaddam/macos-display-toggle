import AppKit
import Carbon
import CoreGraphics

private struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let title: String

    static let standard = Shortcut(
        code: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey | cmdKey), title: "⌃⌥⌘E"
    )

    static func recorded(from event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags
        guard flags.contains(.control) || flags.contains(.command),
              let character = event.charactersIgnoringModifiers?.uppercased(), !character.isEmpty,
              character.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else {
            return nil
        }
        let available: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
            (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
        ]
        let selected = available.filter { flags.contains($0.0) }
        return Shortcut(
            code: UInt32(event.keyCode),
            modifiers: UInt32(selected.reduce(0) { $0 | $1.1 }),
            title: selected.map { $0.2 }.joined() + character
        )
    }
}

struct IdlePolicy {
    var startedAt: TimeInterval
    var blankedAfterInput: TimeInterval?

    func action(now: TimeInterval, idle: TimeInterval, delay: TimeInterval, panelIsOn: Bool) -> Bool? {
        guard delay > 0 else { return nil }
        let lastInput = now - idle
        if let blankedAfterInput {
            return lastInput > blankedAfterInput + 0.25 ? true : nil
        }
        return panelIsOn && now - max(startedAt, lastInput) >= delay ? false : nil
    }
}

@MainActor
final class DisplayControls: NSObject, NSApplicationDelegate {
    private let preferences = UserDefaults.standard
    private let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let shortcutButton = NSButton()
    private let idlePicker = NSPopUpButton()
    private let idleOptions = [0, 1, 5, 10, 30, 60]
    private var idlePolicy = IdlePolicy(startedAt: ProcessInfo.processInfo.systemUptime)
    private var timer: Timer?
    private var registered: EventHotKeyRef?
    private var registrationID: UInt32 = 0
    private var handler: EventHandlerRef?
    private var shortcut = Shortcut.standard
    private var recordingShortcut = false
    private var settingsWindow: NSWindow?

    static func run(showSettings: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controls = DisplayControls()
        app.delegate = controls
        controls.setUp()
        if showSettings {
            DispatchQueue.main.async { controls.showSettings() }
        }
        withExtendedLifetime(controls) { app.run() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    private func setUp() {
        if let data = preferences.data(forKey: "shortcut"),
           let saved = try? JSONDecoder().decode(Shortcut.self, from: data) {
            shortcut = saved
        }
        icon.button?.image = NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: "macOS Display Toggle")
        icon.button?.toolTip = "macOS Display Toggle"
        icon.menu = menu
        menu.addItem(item("Basculer la dalle", action: #selector(toggle)))
        menu.addItem(.separator())
        menu.addItem(item("Réglages…", action: #selector(showSettings)))
        shortcutButton.target = self
        shortcutButton.action = #selector(recordShortcut)
        shortcutButton.bezelStyle = .rounded
        shortcutButton.setAccessibilityLabel("Raccourci clavier")
        idlePicker.target = self
        idlePicker.action = #selector(setIdleDelay)
        idlePicker.setAccessibilityLabel("Extinction après inactivité")
        for minutes in idleOptions {
            let title = minutes == 0 ? "Désactivée" : "\(minutes) min"
            idlePicker.addItem(withTitle: title)
            idlePicker.lastItem?.tag = minutes
        }

        let events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard GetEventKind(event) == UInt32(kEventHotKeyReleased), let context else { return noErr }
            MainActor.assumeIsolated {
                Unmanaged<DisplayControls>.fromOpaque(context).takeUnretainedValue().toggle()
            }
            return noErr
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr || !register(shortcut) {
            report("Le raccourci \(shortcut.title) est indisponible. Choisissez-en un autre dans le menu.")
        }
        refreshSettings()
        updateTimer()
    }

    private func item(_ title: String, action: Selector) -> NSMenuItem {
        let result = NSMenuItem(title: title, action: action, keyEquivalent: "")
        result.target = self
        return result
    }

    private func register(_ new: Shortcut) -> Bool {
        guard handler != nil else { return false }
        if registered != nil, shortcut.code == new.code, shortcut.modifiers == new.modifiers { return true }
        var hotkey: EventHotKeyRef?
        registrationID += 1
        let result = RegisterEventHotKey(
            new.code, new.modifiers, EventHotKeyID(signature: 0x4453504C, id: registrationID),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &hotkey
        )
        guard result == noErr, let hotkey else { return false }
        if let registered { UnregisterEventHotKey(registered) }
        registered = hotkey
        return true
    }

    private func refreshSettings() {
        shortcutButton.title = registered == nil ? "Définir…" : "\(shortcut.title)…"
        idlePicker.selectItem(withTag: preferences.integer(forKey: "idleMinutes"))
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 410, height: 120),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            window.title = "Display Toggle"
            window.isReleasedWhenClosed = false
            let grid = NSGridView(views: [
                [NSTextField(labelWithString: "Raccourci clavier"), shortcutButton],
                [NSTextField(labelWithString: "Extinction après inactivité"), idlePicker]
            ])
            grid.rowSpacing = 16
            grid.columnSpacing = 24
            grid.column(at: 0).xPlacement = .leading
            grid.column(at: 1).xPlacement = .fill
            grid.translatesAutoresizingMaskIntoConstraints = false
            if let content = window.contentView {
                content.addSubview(grid)
                NSLayoutConstraint.activate([
                    grid.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                    grid.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                    grid.widthAnchor.constraint(greaterThanOrEqualToConstant: 330)
                ])
            }
            window.center()
            settingsWindow = window
        }
        NSApplication.shared.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggle() {
        guard !recordingShortcut else { return }
        idlePolicy = IdlePolicy(startedAt: ProcessInfo.processInfo.systemUptime)
        changePanel()
    }

    @objc private func recordShortcut() {
        recordingShortcut = true
        defer { recordingShortcut = false }
        let alert = NSAlert()
        alert.messageText = "Raccourci clavier"
        let instructions = "Appuyez sur une lettre ou un chiffre avec Commande ou Contrôle."
        alert.informativeText = instructions
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1B}"
        alert.addButton(withTitle: "Rétablir ⌃⌥⌘E")
        let status = NSTextField(labelWithString: "")
        status.frame = NSRect(x: 0, y: 0, width: 300, height: 20)
        status.maximumNumberOfLines = 1
        alert.accessoryView = status
        let window = alert.window
        var pending: Shortcut?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, event.window === window, event.keyCode != UInt16(kVK_Escape) else {
                return event
            }
            if event.type == .keyDown {
                pending = Shortcut.recorded(from: event)
                status.stringValue = pending?.title ?? "Incluez Commande ou Contrôle."
            } else if let new = pending, new.code == UInt32(event.keyCode) {
                if self.saveShortcut(new) {
                    NSApplication.shared.stopModal(withCode: .OK)
                } else {
                    status.stringValue = "Raccourci déjà utilisé. Essayez-en un autre."
                }
                pending = nil
            }
            return nil
        }
        NSApplication.shared.activate()
        let result = alert.runModal()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if result == .alertSecondButtonReturn, !saveShortcut(.standard) {
            let warning = NSAlert()
            warning.messageText = "Le raccourci par défaut est déjà utilisé."
            warning.runModal()
        }
    }

    private func saveShortcut(_ new: Shortcut) -> Bool {
        guard register(new), let data = try? JSONEncoder().encode(new) else { return false }
        shortcut = new
        preferences.set(data, forKey: "shortcut")
        refreshSettings()
        return true
    }

    @objc private func setIdleDelay() {
        if idlePolicy.blankedAfterInput != nil { changePanel(true) }
        idlePolicy = IdlePolicy(startedAt: ProcessInfo.processInfo.systemUptime)
        preferences.set(idlePicker.selectedItem?.tag ?? 0, forKey: "idleMinutes")
        updateTimer()
    }

    private func updateTimer() {
        timer?.invalidate()
        timer = nil
        guard idleOptions.dropFirst().contains(preferences.integer(forKey: "idleMinutes")) else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIdle() }
        }
    }

    private func checkIdle() {
        guard let anyInput = CGEventType(rawValue: UInt32.max) else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
        let now = ProcessInfo.processInfo.systemUptime
        let delay = TimeInterval(preferences.integer(forKey: "idleMinutes")) * 60
        let panelIsOn = knownDisplays().contains { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsOnline($0) != 0 }
        guard let wake = idlePolicy.action(now: now, idle: idle, delay: delay, panelIsOn: panelIsOn) else { return }
        idlePolicy.startedAt = now
        if changePanel(wake) {
            idlePolicy.blankedAfterInput = wake ? nil : now - idle
        }
    }
}
