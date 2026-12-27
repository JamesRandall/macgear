import GameController
import GearKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Picture & Sound", systemImage: "tv") { PictureSettings() }
            Tab("Controllers", systemImage: "gamecontroller") { ControllerSettings() }
            Tab("BIOS", systemImage: "memorychip") { BIOSSettings() }
        }
        .frame(width: 580)
    }
}

private struct GeneralSettings: View {
    @State private var s = AppSettings.shared
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    var body: some View {
        Form {
            Picker("When MacGear opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }
            Section("Console") {
                Picker(selection: $s.console) { Text("Whichever the game is for").tag("auto"); Text("Game Gear").tag("gamegear"); Text("Master System").tag("mastersystem"); Text("The First Master System").tag("mastersystem1"); Text("SG-1000").tag("sg1000") } label: { Text("Console"); Text("They’re all related, but not everything runs in all of them. The first Master System has only one height of picture, and doubles only some sprites.") }
                    .onChange(of: s.console) { Machine.shared.setupChanged() }
                Picker(selection: $s.region) { Text("Whichever suits").tag("auto"); Text("America").tag("america"); Text("Europe").tag("europe"); Text("Japan").tag("japan") } label: { Text("Sold in"); Text("Some games change their language or their name. European televisions are slower, at 50 pictures a second. Changing any of these starts the game again.") }
                    .onChange(of: s.region) { Machine.shared.setupChanged() }
                Toggle(isOn: $s.fm) { Text("FM sound"); Text("The Master System had a better sound chip in Japan, and dozens of games sold everywhere have music for it.") }.onChange(of: s.fm) { Machine.shared.setupChanged() }
            }
            Section("Running") {
                Toggle(isOn: $s.rewindEnabled) { Text("Rewind"); Text("Keeps the last minute, to go back to and for the debugger’s backwards steps.") }.onChange(of: s.rewindEnabled) { Machine.shared.optionsChanged() }
                Toggle("Pause when MacGear’s in the background", isOn: $s.pauseInBackground)
            }
            Section("AI Agents") {
                Toggle(isOn: $s.servesAgents) { Text("Let agents attach"); Text("Programs on this Mac, run by you, can work the console with MCP. Changes when MacGear next opens.") }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct PictureSettings: View {
    @State private var s = AppSettings.shared
    var body: some View {
        Form {
            Section("Picture") {
                Picker("Style", selection: $s.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }
                Toggle(isOn: $s.squarePixels) { Text("Square pixels"); Text("Otherwise they’re a little wide, as they really were.") }
            }
            Section("Sound") {
                Slider(value: $s.volume, in: 0...1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker") } maximumValueLabel: { Image(systemName: "speaker.wave.3") }
                    .onChange(of: s.volume) { Machine.shared.applyVolume() }
                Toggle("Mute", isOn: $s.muted).onChange(of: s.muted) { Machine.shared.applyVolume() }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct ControllerSettings: View {
    @State private var s = AppSettings.shared
    @State private var waiting: KeyAction?
    @State private var monitor: Any?
    @State private var connected: [String] = []
    private let columns = [GridItem(.flexible(), spacing: 20), GridItem(.flexible())]

    var body: some View {
        Form {
            Section {
                ForEach(s.ports.indices, id: \.self) { i in
                    Picker("Player \(i + 1)", selection: $s.ports[i]) { ForEach([PortDevice.pad, .phaser, .paddle, .none]) { Text($0.name).tag($0) } }
                        .onChange(of: s.ports[i]) { InputCenter.shared.update() }
                }
                LabeledContent("Connected", value: connected.isEmpty ? "None: the keyboard is player 1" : connected.joined(separator: ", "))
            } header: { Text("Controllers") } footer: { Text("Any controller that works with your Mac works here: the first is player 1, and the second player 2. The mouse is the Light Phaser: point at the picture, and click to fire. It turns the paddle, too, and so do the arrow keys; games that came with one get it without being asked. A Game Gear only has what’s built into it.").foregroundStyle(.secondary) }
            Section {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(KeyAction.allCases) { a in
                        HStack {
                            Text(a.name)
                            Spacer()
                            Button(waiting == a ? "Press a key…" : keys(a)) { wait(a) }.frame(minWidth: 90).foregroundStyle(waiting == a ? Color.accentColor : .primary)
                        }.font(.callout)
                    }
                }
            } header: { HStack { Text("Keyboard"); Spacer(); Button("Restore Defaults") { s.keyMap = KeyAction.standard } } } footer: { Text("Delete clears a key.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).frame(height: 560)
        .onAppear { list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in list() }
        .onDisappear { stop() }
    }
    private func list() { connected = GCController.controllers().map { $0.vendorName ?? "Controller" } }
    private func keys(_ a: KeyAction) -> String {
        let k = s.keyMap.filter { $0.value == a }.keys.sorted().map(KeyAction.keyName)
        return k.isEmpty ? "—" : k.joined(separator: ", ")
    }
    private func wait(_ a: KeyAction) {
        stop()
        waiting = a
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            if e.type == .flagsChanged, e.modifierFlags.isDisjoint(with: [.shift, .control, .option]) { return e }
            var m = s.keyMap.filter { $0.value != a }
            if e.keyCode != 51 { m[e.keyCode] = a }
            if e.keyCode != 53 { s.keyMap = m }
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; waiting = nil }
}

/// What each console starts with, if it's to be a real one.
struct BIOSSettings: View {
    @State private var s = AppSettings.shared
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                row("gamegear", "Game Gear")
                row("mastersystem", "Master System")
                if let error { Text(error).foregroundStyle(.red) }
            } header: { Text("BIOS") } footer: {
                Text("Neither’s needed: without one, a game starts as if it had just been there. If you’ve copied your own console’s to a file you can have it here, with its logo, and whatever game was hidden inside. MacGear can’t include them. Changing one starts the game again.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
    private func row(_ kind: String, _ name: String) -> some View {
        LabeledContent(name) {
            let file = s.bioses[kind] ?? ""
            Text(s.biosURL(file) == nil ? "None" : file).foregroundStyle(.secondary)
            if !file.isEmpty { Button("Remove") { s.bioses[kind] = nil; Machine.shared.setupChanged() } }
            Button("Choose…") { choose(kind, name) }
        }
        .dropDestination(for: URL.self) { u, _ in if let f = u.first { add(f, kind) }; return true }
    }
    private func choose(_ kind: String, _ name: String) {
        let p = NSOpenPanel()
        p.message = "Choose a \(name)’s BIOS"
        if p.runModal() == .OK, let u = p.url { add(u, kind) }
    }
    private func add(_ u: URL, _ kind: String) {
        do { try s.addBIOS(u, for: kind); error = nil; Machine.shared.setupChanged() } catch { self.error = error.localizedDescription }
    }
}
