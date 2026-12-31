import GearKit
import CGtk
import Foundation

/// MacGear on Linux: a GNOME app (GTK 4 and libadwaita), one at a time, so
/// files opened again go to the one that's running. (The Mac's is UI/MacGearApp.swift.)
@MainActor
enum App {
    nonisolated static let name = "MacGear", id = "com.accidentalfish.MacGear", command = "macgear"
    static let repository = "JamesRandall/macgear"
    /// What the shortcuts have in place of the Mac's Command key.
    static let key = "<Control>"
    static let about = "A Game Gear, Master System and SG-1000 emulator, free under the GPL.\n\nThanks to everyone who worked out how the consoles really behave, and wrote it down: SMS Power! above all.\n\nGame Gear, Master System and SG-1000 are somebody else’s trademarks: nobody who made them has anything to do with this."
    static let keywords = "Game Gear and Master System Emulator"

    static func main() -> Int32 {
        MainLoop.install()
        let app = Application(id: AppSettings.isSelfTest ? id + ".SelfTest" : id)
        app.onStartup {
            app.followSystemAppearance()
            Styles.install()
            Commands.install()
            _ = InputCenter.shared
            AppAgent.shared.start()
            Updates.start()
        }
        app.onActivate {
            if let w = app.windows.first { gtk_window_present(w) } else { first() }
        }
        app.onOpen { urls in
            guard let u = urls.first(where: Machine.canOpen) else { if app.windows.isEmpty { first() }; return }
            Machine.shared.open(u)
        }
        app.onShutdown { Machine.shared.switchOff(); AppSettings.store.synchronize() }
        return app.run(CommandLine.arguments)
    }

    private static func first() {
        switch LaunchScreen.preference {
        case .welcome: Windows.open(.welcome)
        case .console: Windows.open(.console)
        case .library: Windows.open(.library)
        }
        if WhatsNew.shouldShowOnLaunch() { MainLoop.after(0.5) { Windows.open(.whatsNew) } }
        if AppSettings.isSelfTest, ProcessInfo.processInfo.environment["MACGEAR_AGENT_SOCKET"] == nil { SelfTest.start() }
    }
}

/// The app's windows, opened from anywhere: one of each.
extension Windows {
    private static var there: [ID: Window] = [:]
    static func existing(_ id: ID) -> Window? { there[id] }

    static func open(_ id: ID) {
        if let w = there[id] { return w.present() }
        let w = make(id)
        there[id] = w
        Commands.shortcuts(w)
        w.onCloseRequest {
            // With the welcome screen as the opening screen, it's a place to come back to: closing the last other window brings it back.
            if id != .welcome, there.count == 1, LaunchScreen.preference == .welcome, !AppSettings.isSelfTest { open(.welcome) }
            return false
        }
        w.onDestroy { there[id] = nil }
        w.onActiveChanged { _ in
            // (Going from one of its windows to another isn't leaving it.)
            MainLoop.after(0.2) { Machine.shared.background(!there.values.contains { $0.isActive }) }
        }
        w.present()
    }
    static func dismiss(_ id: ID) { there[id]?.close() }

    private static func make(_ id: ID) -> Window {
        switch id {
        case .welcome: WelcomeWindow.make()
        case .console: ConsoleWindow.make()
        case .library: LibraryWindow.make()
        case .debugger: DebuggerWindow.make()
        case .video: VideoWindow.make()
        case .chips: ChipsWindow.make()
        case .cartridge: CartridgeWindow.make()
        case .agentSetup: AgentWindows.setup()
        case .agentLog: AgentWindows.log()
        case .whatsNew: WhatsNewWindow.make()
        }
    }
}

/// Everything the menus and shortcuts do.
@MainActor
struct Command {
    let id: String, title: () -> String, keys: [String], on: () -> Bool, ticked: (() -> Bool)?, run: () -> Void
    init(_ id: String, _ title: @autoclosure @escaping () -> String, _ keys: String..., when on: @autoclosure @escaping () -> Bool = true, ticked: (() -> Bool)? = nil, _ run: @escaping () -> Void) {
        (self.id, self.title, self.keys, self.on, self.ticked, self.run) = (id, title, keys, on, ticked, run)
    }
    /// For a menu.
    var item: MenuEntry { MenuItem(title(), "app." + id, accel: keys.first) }
}

@MainActor
enum Commands {
    private static var m: Machine { .shared }
    private static var s: AppSettings { .shared }
    private static func cmd(_ k: String) -> String { App.key + k }

    static let all: [Command] = [
        Command("open", "Open…", cmd("o")) { m.openGame() },
        Command("library", "Game Library", cmd("l")) { Windows.open(.library) },
        Command("again", m.cartridge?.isSource == true ? "Assemble Again" : "Start Again", cmd("b"), when: m.isOn) { m.reload() },
        Command("eject", "Eject", cmd("e"), when: m.isOn) { m.eject() },
        Command("clear-recent", "Clear Recent", when: !s.recentGames.isEmpty) { s.recentGames = [] },
        Command("quick-save", "Quick Save", cmd("s"), when: m.isOn) { m.quickSave() },
        Command("quick-load", "Quick Load", cmd("<Alt>s"), when: m.isOn) { m.quickLoad() },
        Command("save-state", "Save State As…", when: m.isOn) { m.saveStateAs() },
        Command("load-state", "Load State…") { m.loadStateFrom() },
        Command("screenshot", "Save Screenshot", cmd("<Shift>s"), when: m.isOn) { m.screenshot() },
        Command("copy-screenshot", "Copy Screenshot", cmd("<Shift>c"), when: m.isOn) { m.copyScreenshot() },
        Command("record", m.recording == nil ? "Record Movie" : "Stop Recording", cmd("<Shift>r"), when: m.isOn) { m.toggleRecording() },
        Command("square", "Square Pixels", ticked: { s.squarePixels }) { s.squarePixels.toggle() },
        Command("size-1", "Actual Size", cmd("1"), when: m.isOn) { ConsoleWindow.size(1) },
        Command("size-2", "Double Size", cmd("2"), when: m.isOn) { ConsoleWindow.size(2) },
        Command("size-3", "Triple Size", cmd("3"), when: m.isOn) { ConsoleWindow.size(3) },
        Command("full-screen", "Full Screen", "F11") { ConsoleWindow.toggleFullScreen() },
        Command("pause", m.paused ? "Resume" : "Pause", cmd("p"), when: m.isOn) { m.togglePause() },
        Command("speed", "Full Speed", cmd("<Shift>f"), when: m.isOn, ticked: { m.fullSpeed }) { m.toggleSpeed() },
        Command("back-1", "Back 1 Second", when: m.isOn && s.rewindEnabled) { m.rewind(1) },
        Command("back-5", "Back 5 Seconds", cmd("z"), when: m.isOn && s.rewindEnabled) { m.rewind(5) },
        Command("back-30", "Back 30 Seconds", when: m.isOn && s.rewindEnabled) { m.rewind(30) },
        Command("timeline", "Rewind…", cmd("<Alt>z"), when: m.isOn && s.rewindEnabled) { Windows.open(.console); m.showingTimeline = true },
        Command("reset", "Reset", cmd("r"), when: m.isOn) { m.reset() },
        Command("power", "Power Cycle", cmd("<Alt>r"), when: m.isOn) { m.powerCycle() },
        Command("phaser", "Mouse as a Light Phaser", cmd("<Shift>l"), when: m.isOn && !m.isHandheld, ticked: { m.isAiming }) { m.aim(!m.isAiming) },
        Command("cartridge", "About This Game", cmd("i"), when: m.isOn) { Windows.open(.cartridge) },
        Command("mute", "Mute", cmd("<Alt>m"), ticked: { s.muted }) { s.muted.toggle(); m.applyVolume() },
        Command("debugger", "Debugger", cmd("d"), when: m.isOn) { Windows.open(.debugger) },
        Command("video-memory", "Video Memory", cmd("<Shift>d"), when: m.isOn) { Windows.open(.video) },
        Command("hardware", "Hardware", cmd("<Shift>h"), when: m.isOn) { Windows.open(.chips) },
        Command("step-over", "Step Over", "F6", when: m.isOn) { m.debugger.step("over") },
        Command("step-into", "Step Into", "F7", when: m.isOn) { m.debugger.f7(back: false) },
        Command("step-out", "Step Out", "F8", when: m.isOn) { m.debugger.step("out") },
        Command("step-frame", "Next Frame", "F9", when: m.isOn) { m.debugger.step("frame") },
        Command("step-line-over", "Next Source Line", when: m.isOn) { m.debugger.step("line_over") },
        Command("step-line", "Into Source Line", when: m.isOn) { m.debugger.step("line") },
        Command("step-scanline", "Next Scanline", when: m.isOn) { m.debugger.step("scanline") },
        Command("step-interrupt", "Next Interrupt", when: m.isOn) { m.debugger.step("interrupt") },
        Command("step-back", "Step Back", "<Shift>F7", when: m.isOn) { m.debugger.f7(back: true) },
        Command("run-back", "Run Backwards to Breakpoint", "<Shift>F5", when: m.isOn) { m.debugger.shiftF5() },
        Command("load-symbols", "Load Symbols…", when: m.isOn) { m.debugger.loadSymbols() },
        Command("forget-symbols", "Forget Symbols", when: m.isOn && m.debugger.symbolCount > 0) { m.debugger.run("clear_symbols") },
        Command("connect-agent", "Connect an AI Agent…") { Windows.open(.agentSetup) },
        Command("agent-log", "Activity Log") { Windows.open(.agentLog) },
        Command("welcome", "Welcome to \(App.name)") { Windows.open(.welcome) },
        Command("preferences", "Preferences", cmd("comma")) { SettingsWindow.show() },
        Command("shortcuts", "Keyboard Shortcuts", "<Control>question") { ShortcutsWindow.show() },
        Command("whats-new", "What’s New") { Windows.open(.whatsNew) },
        Command("check-updates", "Check for Updates…") { Updates.check() },
        Command("about", "About \(App.name)") { AboutWindow.show() },
        Command("quit", "Quit", "<Control>q") { Application.shared.quit() },
    ]
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func item(_ id: String) -> MenuEntry { byID[id]!.item }
    static func items(_ ids: String...) -> [MenuEntry] { ids.map(item) }
    static func isOn(_ id: String) -> Bool { byID[id]!.on() }

    static func install() {
        let map = OpaquePointer(Application.shared.app), object = Application.shared.object
        for c in all {
            let a = c.ticked.map { t in Action(toggle: c.id, isOn: t()) { _ in c.run() } } ?? Action(c.id) { c.run() }
            g_action_map_add_action(map, a.gAction)
            object.track { a.isEnabled = c.on(); if let t = c.ticked { a.isOn = t() } }
        }
        func choice(_ name: String, _ value: @escaping () -> String, _ set: @escaping (String) -> Void) {
            let a = Action(choice: name, value: value()) { if $0 != value() { set($0) } }
            g_action_map_add_action(map, a.gAction)
            object.track { a.value = value() }
        }
        choice("display", { s.displayStyle.rawValue }) { s.displayStyle = DisplayStyle(rawValue: $0) ?? .screen }
        for (name, run) in [("open-path", { m.open(URL(fileURLWithPath: $0)) }), ("save-slot", { m.quickSave(Int($0) ?? 1) }), ("load-slot", { m.quickLoad(Int($0) ?? 1) })] as [(String, @MainActor (String) -> Void)] {
            let a = Action(about: name, run)
            g_action_map_add_action(map, a.gAction)
            if name != "open-path" { object.track { a.isEnabled = m.isOn } }
        }
    }

    /// They're each window's own, heard as a key comes back up from what has the keyboard: so that a text field keeps its own.
    static func shortcuts(_ w: Window) {
        w.shortcuts(all.filter { !$0.keys.isEmpty }.map { ("app." + $0.id, $0.keys) } + [("window.close", ["<Control>w"])])
    }

    // MARK: Menus

    static var recent: [MenuEntry] { s.recentGames.prefix(10).map { MenuItem(GameLibrary.tidy((($0 as NSString).lastPathComponent as NSString).deletingPathExtension), "app.open-path", target: $0) } }
    static var included: [MenuEntry] { Included.all.compactMap { p in p.url.map { MenuItem(p.title, "app.open-path", target: $0.path) } } }
    static var states: [MenuEntry] {
        [MenuSection { for i in 1..<5 { MenuItem("Save to Slot \(i)", "app.save-slot", target: "\(i)") } },
         MenuSection { for i in 1..<5 { MenuItem("Load Slot \(i)", "app.load-slot", target: "\(i)") } },
         MenuSection { items("save-state", "load-state") }]
    }
    static var game: [MenuEntry] {
        [MenuSection { item("open"); Submenu("Included") { included }; items("again", "eject") },
         MenuSection("Recent") { recent },
         MenuSection { items("phaser", "cartridge") }]
    }
    static var display: [MenuEntry] {
        [MenuSection { for d in DisplayStyle.allCases { MenuItem(d.name, "app.display", target: d.rawValue) } },
         MenuSection { item("square") },
         MenuSection { items("size-1", "size-2", "size-3", "full-screen") }]
    }
    /// The one behind the button with three lines.
    static var main: [MenuEntry] {
        [MenuSection {
             Submenu("Game") { game; MenuSection { items("library", "clear-recent") } }
             Submenu("States and Pictures") { MenuSection { items("quick-save", "quick-load") }; Submenu("Slots") { states }; MenuSection { items("screenshot", "copy-screenshot", "record") } }
             Submenu("View") { display }
             Submenu("Console") {
                 MenuSection { items("pause", "speed", "mute") }
                 MenuSection { items("back-5", "timeline") }
                 MenuSection { items("reset", "power") }
                 MenuSection { items("phaser", "cartridge") }
             }
             Submenu("Debug") {
                 MenuSection { items("debugger", "video-memory", "hardware") }
                 MenuSection { items("step-over", "step-into", "step-out", "step-frame", "step-back", "run-back") }
                 MenuSection { items("load-symbols", "forget-symbols") }
             }
             Submenu("AI Agents") { items("connect-agent", "agent-log") }
         },
         MenuSection { items("welcome", "preferences", "shortcuts") },
         MenuSection { items("whats-new", "check-updates", "about", "quit") }]
    }
    /// A menu that keeps up with what it says.
    static func live(_ w: Widget, _ entries: @escaping () -> [MenuEntry], _ put: @escaping (Menu) -> Void) {
        var old = ""
        w.track {
            let new = entries(), now = String(describing: new)
            if now != old { old = now; put(Menu(entries: new)) }
        }
    }
}

enum Styles {
    @MainActor static func install() {
        let css = """
        .screen { background: black; }
        .slot { color: white; background-color: black; background-image: radial-gradient(420px circle at 20% 30%, \(Look.red.css(0.30)), transparent), radial-gradient(420px circle at 50% 75%, \(Look.green.css(0.20)), transparent), radial-gradient(420px circle at 80% 30%, \(Look.blue.css(0.32)), transparent); }
        .badge { background: alpha(black, 0.72); color: white; border-radius: 99px; padding: 8px 14px; font-weight: 600; }
        .count { background: alpha(currentColor, 0.12); border-radius: 99px; padding: 0 7px; }
        .new { background: @accent_bg_color; color: @accent_fg_color; border-radius: 99px; padding: 2px 8px; font-weight: 700; font-size: 80%; }
        .light-label { font-size: 6.5pt; font-weight: 600; opacity: 0.6; }
        .changed { color: @error_color; }
        .off { text-decoration: line-through; color: @error_color; }
        .mono { font-family: monospace; font-size: 95%; }
        button.voice { padding: 3px 1px; min-width: 0; }
        button.flag { padding: 4px 0; min-width: 0; }
        .video-back { background: #1f1f1f; }
        .over { outline: 4px solid @accent_color; outline-offset: -8px; border-radius: 12px; }
        window.home { color: white; background-color: \(Look.coal.css(1)); background-image: radial-gradient(620px circle at 95% 0%, \(Look.blue.css(0.22)), transparent), radial-gradient(600px circle at 0% 100%, \(Look.red.css(0.14)), transparent), radial-gradient(500px circle at 50% 50%, \(Look.green.css(0.07)), transparent); }
        window.home headerbar { background: transparent; color: white; }
        .hero { font-size: 48pt; font-weight: 800; }
        .home-card { background: \(Look.shell.css(0.75)); border-radius: 18px; padding: 16px; border: 1.5px solid alpha(white, 0.08); }
        .home-card:hover { background: \(Look.shell.css(1)); }
        .home-card.first { border-color: \(Look.red.css(0.5)); } .home-card.second { border-color: \(Look.green.css(0.5)); } .home-card.third { border-color: \(Look.blue.css(0.5)); }
        button.first { background: rgb(204, 41, 51); color: white; } button.second { background: rgb(20, 133, 69); color: white; } button.third { background: rgb(36, 97, 219); color: white; }
        .red { color: \(Look.red.css(1)); } .green { color: \(Look.green.css(1)); } .blue { color: \(Look.blue.css(1)); }
        button.explore { background: alpha(white, 0.05); border-radius: 12px; padding: 12px; } button.explore:hover { background: alpha(white, 0.1); }
        button.tile { padding: 6px; border-radius: 14px; }
        """
        let provider = gtk_css_provider_new()!
        gtk_css_provider_load_from_string(provider, css)
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), OpaquePointer(provider), guint(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
        if let u = Files.shared("icons", source: "Resources/Linux/icons") { gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), u.path) }
    }
}

/// A colour, for CSS and for Cairo.
struct Paint {
    let r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }
    init(_ rgb: Int) { self.init(Double(rgb >> 16 & 255) / 255, Double(rgb >> 8 & 255) / 255, Double(rgb & 255) / 255) }
    init(hue: Double, saturation s: Double, brightness v: Double) {
        let f = { (n: Double) -> Double in let k = (n + hue * 6).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        self.init(f(5), f(3), f(1))
    }
    func css(_ a: Double) -> String { "rgba(\(Int(r * 255)), \(Int(g * 255)), \(Int(b * 255)), \(a))" }
}

/// MacGear's own colours: black, with the three that every picture's made of.
enum Look {
    static let red = Paint(0.96, 0.27, 0.29), green = Paint(0.24, 0.80, 0.45), blue = Paint(0.27, 0.55, 1.0), coal = Paint(0.075, 0.08, 0.095), shell = Paint(0.15, 0.155, 0.175), light = Paint(0.95, 0.96, 0.98)
}

/// What comes with the app: installed in its share folder, or in the source tree.
enum Files {
    static let root: URL? = {
        // (Apps/MacGear/Linux/App.swift.)
        let u = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("Package.swift").path) ? u : nil
    }()
    static let executable = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
    /// Beside the executable, as scripts/install-linux.sh has it.
    static let installed: URL? = {
        let u = executable.deletingLastPathComponent().appendingPathComponent("share")
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("version").path) ? u : nil
    }()
    static func shared(_ name: String, source: String) -> URL? {
        [installed?.appendingPathComponent(name), installed == nil ? root?.appendingPathComponent(source) : nil].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    static var version: String? {
        installed.flatMap { try? String(contentsOf: $0.appendingPathComponent("version"), encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
