import GearKit
import CGtk
import Foundation

@MainActor
enum SettingsWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }
    private(set) static var open: Dialog?

    static func show(_ page: String? = nil) {
        if open != nil { return }
        let pages = ViewStack().add(general(), name: "general", title: "General", icon: "preferences-system-symbolic").add(picture(), name: "picture", title: "Picture & Sound", icon: "video-display-symbolic").add(controllers(), name: "controllers", title: "Controllers", icon: "input-gaming-symbolic")
            .add(bioses(), name: "bios", title: "BIOS", icon: "application-x-firmware-symbolic")
        if let page { pages.visible = page }
        let d = Dialog(title: "Preferences", content: ToolbarView(content: pages).top(HeaderBar(title: pages.switcher(narrow: true))), width: 740, height: 620)
        open = d
        d.onClosed { open = nil }
        d.present(over: Ask.parent)
    }

    /// A switch for a setting, that follows it wherever it's changed.
    static func toggle(_ title: String, _ about: String? = nil, _ path: ReferenceWritableKeyPath<AppSettings, Bool>, _ then: @escaping () -> Void = {}) -> SwitchRow {
        let r = SwitchRow(title, subtitle: about, isOn: s[keyPath: path]) { if s[keyPath: path] != $0 { s[keyPath: path] = $0; then() } }
        r.track { r.isOn = s[keyPath: path] }
        return r
    }
    static func pick<T: Equatable>(_ title: String, _ about: String? = nil, _ all: [(T, String)], _ path: ReferenceWritableKeyPath<AppSettings, T>, _ then: @escaping () -> Void = {}) -> ComboRow {
        let r = ComboRow(title, subtitle: about, items: all.map(\.1), selected: all.firstIndex { $0.0 == s[keyPath: path] } ?? 0) { if s[keyPath: path] != all[$0].0 { s[keyPath: path] = all[$0].0; then() } }
        linux_preferences_combo_row_full_labels(cast(r.widget))
        r.track { r.selected = all.firstIndex { $0.0 == s[keyPath: path] } ?? 0 }
        return r
    }
    private static func general() -> Widget {
        let all = LaunchScreen.allCases
        return PreferencesPage {
            PreferencesGroup {
                ComboRow("When \(App.name) opens, show", items: all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
                Updates.row()
            }
            PreferencesGroup(title: "Console", description: "They’re all related, but not everything runs in all of them. The first Master System has only one height of picture, and doubles only some sprites. Some games change their language or their name by where the console was sold, and European televisions are slower, at 50 pictures a second. Changing any of these starts the game again.") {
                pick("Console", nil, [("auto", "Whichever the game is for"), ("gamegear", "Game Gear"), ("mastersystem", "Master System"), ("mastersystem1", "The First Master System"), ("sg1000", "SG-1000")], \.console) { m.setupChanged() }
                pick("Sold in", nil, [("auto", "Whichever suits"), ("america", "America"), ("europe", "Europe"), ("japan", "Japan")], \.region) { m.setupChanged() }
                toggle("FM sound", "The Master System had a better sound chip in Japan, and dozens of games sold everywhere have music for it.", \.fm) { m.setupChanged() }
            }
            PreferencesGroup(title: "Running") {
                toggle("Rewind", "Keeps the last minute, to go back to and for the debugger’s backwards steps.", \.rewindEnabled) { m.optionsChanged() }
                toggle("Pause when \(App.name)’s in the background", nil, \.pauseInBackground)
            }
            PreferencesGroup(title: "AI Agents") {
                toggle("Let agents attach", "Programs on this computer, run by you, can work the console with MCP. Changes when \(App.name) next opens.", \.servesAgents)
            }
        }
    }

    private static func picture() -> Widget {
        let volume = Scale(value: s.volume, range: 0...1, step: 0.05) { s.volume = $0; m.applyVolume() }.drawValue(false).size(width: 240).accessibleLabel("Volume")
        return PreferencesPage {
            PreferencesGroup(title: "Picture") {
                pick("Style", nil, DisplayStyle.allCases.map { ($0, $0.name) }, \.displayStyle)
                toggle("Square pixels", "Otherwise they’re a little wide, as they really were.", \.squarePixels)
            }
            PreferencesGroup(title: "Sound") {
                ActionRow("Volume").suffix(volume)
                toggle("Mute", nil, \.muted) { m.applyVolume() }
            }
        }
    }

    private static func controllers() -> Widget {
        let connected = ActionRow("Connected"), kinds: [PortDevice] = [.pad, .phaser, .paddle, .none]
        connected.track { let n = InputCenter.shared.names; connected.subtitle = n.isEmpty ? "None: the keyboard is player 1" : n.joined(separator: ", ") }
        let ports = s.ports.indices.map { i in
            let r = ComboRow("Player \(i + 1)", items: kinds.map(\.name), selected: kinds.firstIndex(of: s.ports[i]) ?? 0) { if s.ports[i] != kinds[$0] { s.ports[i] = kinds[$0]; InputCenter.shared.update() } }
            r.track { r.selected = kinds.firstIndex(of: s.ports[i]) ?? 0 }
            return r
        }
        return PreferencesPage {
            PreferencesGroup(title: "Controllers", description: "Any controller that works with your computer works here: the first is player 1, and the second player 2. The mouse is the Light Phaser: point at the picture, and click to fire. It turns the paddle, too, and so do the arrow keys; games that came with one get it without being asked. A Game Gear only has what’s built into it.") { ports; connected }
            PreferencesGroup(title: "Keyboard", description: "Click a key to change it. Backspace clears it, and Esc leaves it as it was.") { KeyRows.make(KeyAction.allCases) }.headerSuffix(Button("Restore Defaults") { s.keyMap = KeyAction.standard }.style("flat"))
        }
    }

    /// What each console starts with, if it's to be a real one.
    private static func bioses() -> Widget {
        func row(_ kind: String, _ name: String) -> ActionRow {
            func add(_ u: URL) { do { try s.addBIOS(u, for: kind); m.setupChanged() } catch { Ask.tell("BIOS", error.localizedDescription) } }
            let remove = Button("Remove") { s.bioses[kind] = nil; m.setupChanged() }.align(vertical: GTK_ALIGN_CENTER)
            let r = ActionRow(name).suffix(remove).suffix(Button("Choose…") { Platform.choose([], "Choose a \(name)’s BIOS", add) }.align(vertical: GTK_ALIGN_CENTER))
            r.track {
                let file = s.bioses[kind] ?? ""
                r.subtitle = s.biosURL(file) == nil ? "None" : file
                remove.isVisible = !file.isEmpty
            }
            r.onDropFiles { u, _, _ in if let f = u.first { add(f) }; return true }
            return r
        }
        return PreferencesPage {
            PreferencesGroup(title: "BIOS", description: "Neither’s needed: without one, a game starts as if it had just been there. If you’ve copied your own console’s to a file you can have it here, with its logo, and whatever game was hidden inside. \(App.name) can’t include them. Changing one starts the game again.") {
                row("gamegear", "Game Gear")
                row("mastersystem", "Master System")
            }
        }
    }
}

/// Which keys do what, to change.
@MainActor
enum KeyRows {
    private static var s: AppSettings { .shared }
    static func make(_ all: [KeyAction]) -> [Widget] { all.map(row) }
    private static func row(_ a: KeyAction) -> Widget {
        let b = Button().align(vertical: GTK_ALIGN_CENTER).size(width: 130)
        var waiting = false
        func label() {
            let k = s.keyMap.filter { $0.value == a }.keys.sorted().map(KeyAction.keyName)
            b.label = waiting ? "Press a key…" : k.isEmpty ? "—" : k.joined(separator: ", ")
        }
        b.track { label() }
        b.onClicked { waiting = true; b.grabFocus(); label() }
        let keys = KeyController()
        keys.phase(GTK_PHASE_CAPTURE)
        keys.onPressed { _, code, _ in
            guard waiting, let k = PCKeys.macCode(code) else { return false }
            waiting = false
            var m = s.keyMap.filter { $0.value != a }
            if k != 51 { m[k] = a }
            if k != 53 { s.keyMap = m }
            label()
            return true
        }
        b.add(keys)
        let focus = FocusController()
        focus.onLeave { waiting = false; label() }
        b.add(focus)
        return ActionRow(a.name).suffix(b)
    }
}
