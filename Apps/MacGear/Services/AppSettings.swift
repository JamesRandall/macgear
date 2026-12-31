import Foundation
import GearKit
import Observation

/// What Settings remembers.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Self-tests keep their settings (and files) apart from the user's.
    nonisolated static let selfTestFolder: URL? = ProcessInfo.processInfo.environment["MACGEAR_SELFTEST"].map { URL(fileURLWithPath: $0) }
    nonisolated static var isSelfTest: Bool { selfTestFolder != nil }
    nonisolated(unsafe) static let store: UserDefaults = {
        #if os(Linux)
        guard isSelfTest else { return KeptDefaults(suiteName: nil)! }
        #else
        guard isSelfTest else { return .standard }
        #endif
        let d = UserDefaults(suiteName: "com.accidentalfish.macgear.selftest")!
        d.removePersistentDomain(forName: "com.accidentalfish.macgear.selftest")
        return d
    }()
    /// Application Support/MacGear.
    nonisolated static let folder: URL = {
        let base = selfTestFolder?.appendingPathComponent("Support")
            ?? URL.applicationSupportDirectory.appendingPathComponent("MacGear")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    nonisolated static func folder(_ name: String) -> URL {
        let u = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func get<T>(_ key: String, _ or: T) -> T { store.object(forKey: key) as? T ?? or }
    private static func set(_ key: String, _ v: Any?) { store.set(v, forKey: key) }

    var displayStyle = DisplayStyle(rawValue: get("displayStyle", "")) ?? .screen { didSet { Self.set("displayStyle", displayStyle.rawValue) } }
    /// Dots as wide as they're tall, and not as a television has them.
    var squarePixels = get("squarePixels", false) { didSet { Self.set("squarePixels", squarePixels) } }
    var volume = get("volume", 0.8) { didSet { Self.set("volume", volume) } }
    var muted = get("muted", false) { didSet { Self.set("muted", muted) } }
    /// Where the console was sold, and which it is: "auto" goes by the game.
    var region = get("region", "auto") { didSet { Self.set("region", region) } }
    var console = get("console", "auto") { didSet { Self.set("console", console) } }
    /// A Master System has the FM sound unit.
    var fm = get("fm", true) { didSet { Self.set("fm", fm) } }
    /// The files of BIOSes to start from, by which console they're for. There needn't be any.
    var bioses: [String: String] = get("bioses", [:]) { didSet { Self.set("bioses", bioses) } }
    var setup: Setup {
        let b = bioses.compactMapValues { biosURL($0)?.path }
        return Setup(region: region, console: console, fm: fm, bios: b.isEmpty ? nil : b)
    }
    var rewindEnabled = get("rewind", true) { didSet { Self.set("rewind", rewindEnabled) } }
    var pauseInBackground = get("pauseInBackground", false) { didSet { Self.set("pauseInBackground", pauseInBackground) } }
    var servesAgents = get("servesAgents", true) { didSet { Self.set("servesAgents", servesAgents) } }
    /// What's in each port. (A Game Gear has none, and its pad's always there.)
    var ports: [PortDevice] = (0..<Gear.ports).map { PortDevice(rawValue: UInt8(clamping: get("port\($0)", 1))) ?? .pad } {
        didSet { for (i, p) in ports.enumerated() { Self.set("port\(i)", Int(p.rawValue)) } }
    }
    var recentGames: [String] = get("recentGames", []) { didSet { Self.set("recentGames", recentGames) } }
    var keyMap: [UInt16: KeyAction] = KeyAction.load() { didSet { KeyAction.save(keyMap) } }

    func remember(_ game: URL) {
        recentGames = Array(([game.path] + recentGames.filter { $0 != game.path }).prefix(12))
    }

    // MARK: BIOSes

    nonisolated static let biosKinds = ["gamegear", "mastersystem"]
    static var biosFolder: URL { folder("BIOS") }
    func biosURL(_ file: String) -> URL? {
        guard !file.isEmpty else { return nil }
        let u = Self.biosFolder.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    /// Keeps a copy of a BIOS, and uses it.
    func addBIOS(_ u: URL, for kind: String) throws {
        guard let r = try Gear.command("bios", ["path": u.path]) as? JSON, r["valid"] as? Bool == true else { throw GearError("“\(u.lastPathComponent)” isn’t the size a BIOS is.") }
        let to = Self.biosFolder.appendingPathComponent(u.lastPathComponent)
        if to.standardizedFileURL != u.standardizedFileURL {
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.copyItem(at: u, to: to)
        }
        bioses[kind] = u.lastPathComponent
    }

    /// Something that comes with the app: in its Resources, or in the source tree's.
    nonisolated static func resource(_ name: String) -> URL? {
        #if os(Linux)
        Files.shared(name, source: "resources/" + name)
        #else
        [Bundle.main.resourceURL, URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../resources").standardized]
            .compactMap { $0?.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
        #endif
    }
}

enum DisplayStyle: String, CaseIterable, Identifiable {
    /// The Game Gear's is its LCD, and the others' a television.
    case screen, sharp, smooth, crt, lcd
    var id: Self { self }
    var name: String {
        switch self {
        case .screen: "Its Own Screen"
        case .sharp: "Sharp Pixels"
        case .smooth: "Smooth"
        case .crt: "Television"
        case .lcd: "Handheld LCD"
        }
    }
}
