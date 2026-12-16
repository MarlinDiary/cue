import AppKit
import Carbon.HIToolbox
import SwiftData
import SwiftUI

/// Looking a word up from anywhere on the Mac (user, 2026-11-20: "弄个快捷键，方便我…在任何页面的话，快速的把这个单词…
/// 搜索，并且…搜的同时的话，就知道它是什么意思了"): ⌥⇧Space, or the key chosen in Settings, in any app, or ⌘L in Cue,
/// brings up a field over whatever is in front, where Spotlight's comes, without taking the app in front away. What is
/// typed is looked up among the wall's cards as it is typed (`LookupView`), with their meanings; Return opens the card
/// in Cue, or, for a word the wall hasn't, adds it to the wall and shows its entry right there as AI writes it
/// (`LookupEntry`). Escape, or a click elsewhere, puts the field away.
@Observable
final class Lookup: NSObject, NSWindowDelegate {
    static let shared = Lookup()

    /// What is typed into the field.
    var query = ""
    /// Counted up each time the field comes up, for it to take the typing with what was there selected.
    var opened = 0
    /// The card added from the field, whose entry shows under it as AI writes it, until something else is typed.
    var result: UUID?
    /// The key that brings the field up from any app; none if taken away in Settings.
    var shortcut: Shortcut? = Shortcut.saved {
        didSet {
            Shortcut.saved = shortcut
            register()
        }
    }
    /// While Settings waits for a new key, the old one is let go, for pressing it again to be heard there.
    var recording = false {
        didSet { register() }
    }

    /// Brings Cue's window back, if it was closed (`MainView` gives it).
    @ObservationIgnored var showWindow: () -> Void = {}
    @ObservationIgnored private var panel: LookupPanel?
    @ObservationIgnored private(set) var container: ModelContainer?
    @ObservationIgnored private var window: MacWindow?
    @ObservationIgnored private var registered: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?

    /// Sets up the field for Cue's words and window, and listens for the shortcut from anywhere.
    func attach(container: ModelContainer, window: MacWindow) {
        self.container = container
        self.window = window
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), Self.hotKeyPressed, 1, &pressed, nil, &handler)
        register()
    }

    /// The shortcut, from Carbon: the only way to hear a key pressed in another app without asking for Accessibility.
    private nonisolated static let hotKeyPressed: EventHandlerUPP = { _, _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { Lookup.shared.toggle() } }
        return noErr
    }

    private func register() {
        if let registered {
            UnregisterEventHotKey(registered)
            self.registered = nil
        }
        guard handler != nil, let shortcut, !recording else { return }
        let id = EventHotKeyID(signature: OSType(0x4375_6521), id: 1)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0,
                                         &registered)
        #if DEBUG
        FileHandle.standardError.write(Data("lookup: \(shortcut.shown) registered with status \(status)\n".utf8))
        #else
        _ = status
        #endif
    }

    func toggle() {
        if panel?.isVisible == true { close() } else { open() }
    }

    func open() {
        guard let container else { return }
        let panel = self.panel ?? makePanel(container: container)
        self.panel = panel
        place(panel)
        opened += 1
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
        result = nil
    }

    /// The card for a word looked up, in Cue's window.
    func show(_ id: UUID) {
        close()
        window?.picked = id
        window?.wordChat = false
        window?.mode = .words
        bringCueForward()
    }

    /// A word looked up goes up on the wall from Cue's window, as if typed into its field: when AI must first be
    /// agreed to, or paid for, which the window asks.
    func add(_ text: String) {
        close()
        window?.mode = .words
        window?.addRequest = text
        bringCueForward()
    }

    private func bringCueForward() {
        NSApp.activate()
        showWindow()
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func makePanel(container: ModelContainer) -> LookupPanel {
        let content = NSHostingView(rootView: LookupView(lookup: self).modelContainer(container))
        content.sizingOptions = []
        let panel = LookupPanel(contentView: content)
        panel.delegate = self
        return panel
    }

    /// A little above the middle of the screen the pointer is on, where Spotlight's field comes.
    private func place(_ panel: LookupPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = screen.visibleFrame
        let size = LookupPanel.size
        let top = frame.maxY - frame.height * 0.2
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: top - size.height, width: size.width,
                              height: size.height), display: false)
    }
}

/// The field's window: no frame of its own (the field draws its glass), over every app and every space, taking the
/// keys without making Cue the app in front.
final class LookupPanel: NSPanel {
    /// Room for the field and its results; what isn't drawn on is clear, and clicks there go through.
    static let size = CGSize(width: 680, height: 660)

    init(contentView: NSView) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        self.contentView = contentView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        Lookup.shared.close()
    }
}

/// A key with its modifiers, as Carbon registers it and as menus show it ("⌥⇧Space").
struct Shortcut: Codable, Equatable {
    /// The key, a virtual key code (`kVK_Space`).
    var keyCode: UInt32
    /// Carbon's modifiers (`optionKey`, `shiftKey`, …).
    var modifiers: UInt32
    /// The key as it is named under the modifiers: "Space", "L", "F5".
    var key: String

    /// ⌥⇧Space: ⌥Space switches the input source on the user's Macs, and ChatGPT's launcher takes it too
    /// (2026-11-20); ⌃⌥Space is the next input source, ⌘Space Spotlight, ⌥⌘Space Finder's search, ⌃⌘Space the emoji.
    static let standard = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey | optionKey), key: "Space")

    private static let savedKey = "lookupShortcut"

    /// The shortcut chosen in Settings, the standard one if none was, nil if it was taken away.
    static var saved: Shortcut? {
        get {
            guard let data = UserDefaults.standard.data(forKey: savedKey) else { return standard }
            do { return try JSONDecoder().decode(Shortcut?.self, from: data) } catch { return standard }
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: savedKey)
        }
    }

    /// The modifiers in the order menus show them, then the key.
    var shown: String {
        let symbols: [(Int, String)] = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    /// The key pressed, if it is held with ⌘, ⌥ or ⌃: alone, or with ⇧ only, it would take typing from every app.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖",
            kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
            kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11",
            kVK_F12: "F12",
        ]
        let code = Int(event.keyCode)
        guard let key = named[code] ?? event.characters(byApplyingModifiers: [])?.uppercased(), !key.isEmpty,
              key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        self.init(keyCode: UInt32(code), modifiers: UInt32(modifiers), key: key)
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }
}
