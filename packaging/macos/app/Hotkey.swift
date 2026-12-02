import Carbon.HIToolbox
import Cocoa

// The hotkey: a key combination that opens the picker for the link in the
// clipboard, whichever app is in front. Copy a link, press the keys, choose
// a browser. It does what "Choose Browser for Copied Link…" in the menu
// does, without the way to the menu bar.
//
// macOS has two ways to hear about a key that is pressed in another app. One
// is to watch every key, with an event tap or a global monitor. That takes
// the Accessibility or the Input Monitoring permission, and it only listens:
// the app in front would get the keys as well. The other is to register one
// combination with the window server (RegisterEventHotKey, a Carbon call
// that is still what there is for this). That takes no permission, and the
// app is told about that combination and about no other key. It is the one
// used here.
//
// What it costs is that a registered combination is this app's alone: while
// SuperSurfer runs, no other app sees it pressed. So the choices below are
// combinations nothing else is known to use.

/// The key combination that opens the picker for the link in the clipboard.
enum Hotkey: String, CaseIterable {
    /// The three keys left of the space bar, and the key for pasting. No use
    /// of it by macOS or by a common app is known.
    case controlOptionCommandV = "control-option-command-v"
    /// Shorter. The text fields of macOS have it for "one word back", which
    /// is given up with it.
    case controlOptionB = "control-option-b"
    /// Without ⌥, for whoever has ⌃⌥ taken already: the commands of
    /// VoiceOver begin with it.
    case controlShiftCommandV = "control-shift-command-v"
    case off

    /// What holds while nothing was chosen.
    static let standard = Hotkey.controlOptionCommandV

    private static let defaultsKey = "hotkey"

    static var current: Hotkey {
        get {
            return stored(UserDefaults.standard.string(forKey: defaultsKey))
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    /// The choice a stored value stands for.
    static func stored(_ value: String?) -> Hotkey {
        return value.flatMap { Hotkey(rawValue: $0) } ?? standard
    }

    /// The way a menu writes it.
    var title: String {
        switch self {
        case .controlOptionCommandV: return "⌃⌥⌘V"
        case .controlOptionB: return "⌃⌥B"
        case .controlShiftCommandV: return "⌃⇧⌘V"
        case .off: return tr("Off", "Aus")
        }
    }

    /// The same in words, for whoever does not read the signs.
    var spelledOut: String {
        switch self {
        case .controlOptionCommandV: return tr("Control-Option-Command-V", "Control-Wahl-Befehl-V")
        case .controlOptionB: return tr("Control-Option-B", "Control-Wahl-B")
        case .controlShiftCommandV: return tr("Control-Shift-Command-V", "Control-Umschalt-Befehl-V")
        case .off: return ""
        }
    }

    /// The letter key, the way a menu entry takes it.
    var letter: String {
        switch self {
        case .controlOptionCommandV, .controlShiftCommandV: return "v"
        case .controlOptionB: return "b"
        case .off: return ""
        }
    }

    /// The same key by its number, which is its place on the keyboard: where
    /// a QWERTY and a QWERTZ keyboard have the letter.
    var keyCode: UInt32? {
        switch self {
        case .controlOptionCommandV, .controlShiftCommandV: return UInt32(kVK_ANSI_V)
        case .controlOptionB: return UInt32(kVK_ANSI_B)
        case .off: return nil
        }
    }

    /// The keys held with it. Each choice has ⌃ in it: macOS 15 came out
    /// refusing combinations made of ⌥ and ⇧ alone.
    var modifiers: NSEvent.ModifierFlags {
        switch self {
        case .controlOptionCommandV: return [.control, .option, .command]
        case .controlOptionB: return [.control, .option]
        case .controlShiftCommandV: return [.control, .shift, .command]
        case .off: return []
        }
    }

    /// The same keys the way Carbon counts them.
    var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.control) {
            mask |= UInt32(controlKey)
        }
        if modifiers.contains(.option) {
            mask |= UInt32(optionKey)
        }
        if modifiers.contains(.shift) {
            mask |= UInt32(shiftKey)
        }
        if modifiers.contains(.command) {
            mask |= UInt32(cmdKey)
        }
        return mask
    }

    // MARK: - Self-test

    static func selfTest(_ check: (String, Bool) -> Void) {
        check(
            "hotkey: ⌃⌥⌘V unless something else was chosen",
            stored(nil) == .controlOptionCommandV && stored("f13") == .controlOptionCommandV
                && stored("control-option-b") == .controlOptionB && stored("off") == .off
        )
        // Numbers and not names on the right: what macOS is handed.
        check(
            "hotkey: ⌃⌥⌘V is key 9 with Carbon's ⌃, ⌥ and ⌘",
            Hotkey.controlOptionCommandV.keyCode == 9 && Hotkey.controlOptionCommandV.carbonModifiers == 0x1900
        )
        check(
            "hotkey: ⌃⌥B is key 11 with ⌃ and ⌥, ⌃⇧⌘V is key 9 with ⌃, ⇧ and ⌘",
            Hotkey.controlOptionB.keyCode == 11 && Hotkey.controlOptionB.carbonModifiers == 0x1800
                && Hotkey.controlShiftCommandV.keyCode == 9 && Hotkey.controlShiftCommandV.carbonModifiers == 0x1300
        )
        let combinations = allCases.filter { $0 != .off }
        check(
            "hotkey: every combination has ⌃ or ⌘ in it, a key, and a letter for the menu",
            combinations.allSatisfy { choice in
                !choice.modifiers.intersection([.control, .command]).isEmpty
                    && choice.keyCode != nil && !choice.letter.isEmpty && !choice.spelledOut.isEmpty
            }
        )
        check(
            "hotkey: no two choices are the same keys, and off is none",
            Set(combinations.map { "\($0.keyCode ?? 0) \($0.carbonModifiers)" }).count == combinations.count
                && Set(allCases.map { $0.title }).count == allCases.count
                && Hotkey.off.keyCode == nil && Hotkey.off.modifiers.isEmpty
        )
    }
}

/// What macOS calls when a registered combination is pressed. A C function,
/// which can hold on to nothing, so it goes by way of the one controller
/// there is.
private func hotkeyEvent(
    _ call: EventHandlerCallRef?,
    _ event: EventRef?,
    _ context: UnsafeMutableRawPointer?
) -> OSStatus {
    return HotkeyController.shared.handle(event)
}

/// Registers the chosen combination with macOS and hears it pressed.
final class HotkeyController {
    static let shared = HotkeyController()

    /// What marks a hot key as this app's: four letters, "SSrf", and a
    /// number. Both come back with the event.
    private static let signature: OSType = 0x5353_7266
    private static let number: UInt32 = 1

    // Main thread only.
    private var handler: EventHandlerRef?
    /// The combination macOS has registered for this app, if any.
    private var registration: EventHotKeyRef?
    /// What macOS answered instead, when it did not register the choice.
    private var refusal: OSStatus?
    private var pressed: (() -> Void)?
    /// Whether the app's own menu is open. The keys are not registered
    /// while it is: see `menuOpened`.
    private var menuIsOpen = false
    /// When a picker or a message of the app's last went away, by the clock
    /// that events are dated with.
    private var lastDismissal: EventTime = 0
    /// How long after that a press still counts as one from before. Only
    /// there in case macOS should date a press it held back with the moment
    /// it hands it over.
    private static let leeway: EventTime = 0.25

    private init() {}

    /// Registers the chosen combination. From then on `pressed` runs, on the
    /// main thread, each time it is pressed.
    func start(pressed: @escaping () -> Void) {
        self.pressed = pressed
        refresh()
    }

    /// Gives back the combination that is registered and registers the one
    /// that is chosen now. While the choice is "off" nothing is registered.
    func refresh() {
        unregister()
        refusal = nil
        if Hotkey.current == .off {
            HotkeyController.trace("off")
        }
        register()
    }

    /// The app's own menu has opened. It shows the keys beside its entry for
    /// the copied link, and a menu acts on the keys it shows, if they get to
    /// it. Registered keys do not: macOS keeps them from whatever is in
    /// front, and holds the press back until the menu has closed. So they
    /// are not registered for as long as the menu is open.
    func menuOpened() {
        menuIsOpen = true
        if registration != nil {
            unregister()
            HotkeyController.trace("\(Hotkey.current.title) is left to SuperSurfer's menu while that is open")
        }
    }

    func menuClosed() {
        menuIsOpen = false
        register()
    }

    private func unregister() {
        if let old = registration {
            UnregisterEventHotKey(old)
            registration = nil
        }
    }

    /// Registers the chosen combination, unless it is registered already,
    /// the choice is "off", or the app's own menu is open.
    private func register() {
        let wanted = Hotkey.current
        guard registration == nil, !menuIsOpen, let keyCode = wanted.keyCode, listen() else {
            return
        }
        var made: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            wanted.carbonModifiers,
            EventHotKeyID(signature: HotkeyController.signature, id: HotkeyController.number),
            GetEventDispatcherTarget(),
            0,
            &made
        )
        if status == noErr, let made = made {
            registration = made
            refusal = nil
            HotkeyController.trace("\(wanted.title) is registered")
        } else {
            refusal = status
            HotkeyController.trace("macOS did not register \(wanted.title): error \(status)")
        }
    }

    /// Tells macOS where to send word of the keys. Once is enough for every
    /// combination that is registered afterwards.
    private func listen() -> Bool {
        if handler != nil {
            return true
        }
        // One kind of event: a hot key going down.
        let kind = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))]
        let status = InstallEventHandler(GetEventDispatcherTarget(), hotkeyEvent, 1, kind, nil, &handler)
        if status != noErr {
            handler = nil
            refusal = status
            HotkeyController.trace("macOS takes no listener for hot keys: error \(status)")
        }
        return status == noErr
    }

    /// To be called when a picker or a message of the app's has gone away.
    ///
    /// While a menu is up, macOS holds back a press of the keys and hands it
    /// over once the menu has closed. Somebody who presses the keys a second
    /// time with the picker up would get the picker again as soon as it is
    /// closed. A press is dated, though, so one from before this moment can
    /// be told from a new one.
    func noteDismissal() {
        lastDismissal = GetCurrentEventTime()
    }

    /// The combination was pressed, or so the event says that macOS sent.
    fileprivate func handle(_ event: EventRef?) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(
            event,
            UInt32(kEventParamDirectObject),
            UInt32(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &id
        )
        guard status == noErr, id.signature == HotkeyController.signature, id.id == HotkeyController.number else {
            return OSStatus(eventNotHandledErr)
        }
        let made = GetEventTime(event)
        if made < lastDismissal + HotkeyController.leeway {
            HotkeyController.trace(String(
                format: "\(Hotkey.current.title) pressed %.2f s before a picker or a message went away: not a new press",
                lastDismissal - made
            ))
            return noErr
        }
        HotkeyController.trace("\(Hotkey.current.title) pressed")
        pressed?()
        return noErr
    }

    private func choose(_ hotkey: Hotkey) {
        Hotkey.current = hotkey
        // Also for the choice that is made already: macOS is asked once more
        // for a combination it did not register before.
        refresh()
    }

    // MARK: - Menu

    /// Puts the keys beside a menu entry, where menus show them, unless
    /// macOS did not register them.
    func mark(_ item: NSMenuItem) {
        let current = Hotkey.current
        guard current != .off, refusal == nil else {
            return
        }
        item.keyEquivalent = current.letter
        item.keyEquivalentModifierMask = current.modifiers
    }

    /// The "Hotkey for Copied Link" entry of the status menu, built for the
    /// state as it is right now.
    func menuItem() -> NSMenuItem {
        let current = Hotkey.current
        if refusal != nil {
            // Refused before. Whatever had the keys may have let go of them.
            refresh()
        }
        let refused = refusal != nil

        var entries: [NSMenuItem] = [MenuItems.note(tr(
            "Opens the picker for the copied link, in any app",
            "Öffnet die Auswahl für den kopierten Link, in jeder App"
        ))]
        for choice in Hotkey.allCases {
            let item = ActionMenuItem(choice.title) { [weak self] in
                self?.choose(choice)
            }
            item.state = choice == current ? .on : .off
            if !choice.spelledOut.isEmpty {
                item.toolTip = choice.spelledOut
            }
            entries.append(item)
        }
        if refused {
            let code = refusal.map { " (\($0))" } ?? ""
            entries.append(.separator())
            entries.append(MenuItems.note(tr(
                "⚠︎ macOS did not register \(current.title)\(code). Choose another.",
                "⚠︎ macOS hat \(current.title) nicht registriert\(code). Wähle eine andere."
            )))
        }

        let title = tr("Hotkey for Copied Link: \(current.title)", "Tastenkürzel für kopierten Link: \(current.title)")
        return MenuItems.submenu(refused ? "⚠︎ " + title : title, items: entries)
    }

    /// With `--resident`, one line on stderr when the keys are registered,
    /// given back or pressed.
    private static func trace(_ message: String) {
        guard AppDelegate.traceToStderr else {
            return
        }
        fputs("SuperSurfer: hotkey: \(message)\n", stderr)
    }
}
