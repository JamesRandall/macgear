import CGear
import Foundation

public typealias JSON = [String: Any]

public struct GearError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Picture: Sendable {
    /// A Game Gear's 160 by 144, or 256 by 192, 224 or 240.
    public var width = 256, height = 192
    /// RGBA, a byte each.
    public var pixels = [UInt32](repeating: 0xFF00_0000, count: 256 * 192)
    public var number: UInt64 = 0
    /// From a European console, whose televisions had more lines.
    public var isPAL = false
    public init() {}

    /// It's a Game Gear's own little screen.
    public var isLCD: Bool { width == 160 }
    /// Its shape on the screen it was for: neither has square dots.
    public var aspect: Double { Double(width) * (isLCD ? 6.0 / 5 : isPAL ? 11.0 / 8 : 8.0 / 7) / Double(height) }
}

/// How a console's to be set up. What isn't said is left to whoever's asked.
public struct Setup: Sendable, Equatable {
    /// "auto", "america", "europe" or "japan"
    public var region: String?
    /// "auto", which goes by the game, "gamegear", "mastersystem", "mastersystem1" or "sg1000"
    public var console: String?
    /// A Master System has the FM sound that was sold in Japan.
    public var fm: Bool?
    /// Files to start from, by "gamegear" and "mastersystem". Neither's needed.
    public var bios: [String: String]?
    /// What's in the cartridge besides its ROM, for when it can't be told.
    public var mapper: String?
    public init(region: String? = nil, console: String? = nil, fm: Bool? = nil, bios: [String: String]? = nil, mapper: String? = nil) {
        (self.region, self.console, self.fm, self.bios, self.mapper) = (region, console, fm, bios, mapper)
    }
    /// From an agent's or an editor's arguments.
    public init(_ j: JSON) {
        let bios = (j["bios"] as? String).map { ["gamegear": $0, "mastersystem": $0] }
        self.init(region: j["region"] as? String, console: j["console"] as? String, fm: j["fm"] as? Bool, bios: bios, mapper: j["mapper"] as? String)
    }
    public func or(_ o: Setup) -> Setup { Setup(region: region ?? o.region, console: console ?? o.console, fm: fm ?? o.fm, bios: bios ?? o.bios, mapper: mapper ?? o.mapper) }
    var json: JSON {
        var j: JSON = ["region": region ?? "auto", "console": console ?? "auto", "fm": fm ?? true]
        if let bios { j["bios"] = bios }
        if let mapper { j["mapper"] = mapper }
        return j
    }
}

/// What a controller port has in it.
public enum PortDevice: UInt8, CaseIterable, Sendable, Codable, Identifiable {
    case none, pad, phaser, paddle
    public var id: Self { self }
    /// As the core calls it.
    public var word: String { ["none", "pad", "phaser", "paddle"][Int(rawValue)] }
    public var name: String { ["Nothing", "Pad", "Light Phaser", "Paddle"][Int(rawValue)] }
}

/// A controller's buttons, as the core numbers them.
public struct PadButtons: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let names = ["up", "down", "left", "right", "1", "2", "start", "reset"]
    public init?(name: String) {
        let n = name.lowercased()
        guard let i = Self.names.firstIndex(of: n == "pause" ? "start" : n) else { return nil }
        self.init(rawValue: 1 << UInt16(i))
    }
    public static let up = PadButtons(rawValue: 1), down = PadButtons(rawValue: 2), left = PadButtons(rawValue: 4), right = PadButtons(rawValue: 8)
    /// 1's also a Light Phaser's trigger; and Start's the Pause button of a Master System.
    public static let one = PadButtons(rawValue: 0x10), two = PadButtons(rawValue: 0x20), start = PadButtons(rawValue: 0x40), reset = PadButtons(rawValue: 0x80)
}

public struct PadState: Sendable, Equatable {
    public var kind = PortDevice.pad
    public var buttons: PadButtons = []
    /// Where a Light Phaser's pointing, of 256 across the picture, and −1 for off it; or how far round a paddle is, up to 255, in `x`.
    public var x = 0, y = 0
    public init(kind: PortDevice = .pad, buttons: PadButtons = [], x: Int = 0, y: Int = 0) {
        (self.kind, self.buttons, self.x, self.y) = (kind, buttons, x, y)
    }
}

/// A console with a game in: the Rust core's session. Not thread-safe: use it from one thread at a time.
public final class Gear: @unchecked Sendable {
    public enum Stop: Int32 { case ran, frame, debugger }
    public static let soundRate = Double(GEAR_SOUND_RATE)
    public static let thumbnailSize = (width: Int(GEAR_THUMB_WIDTH), height: Int(GEAR_THUMB_HEIGHT))
    public static let regions = ["auto", "america", "europe", "japan"], consoles = ["auto", "gamegear", "mastersystem", "mastersystem1", "sg1000"]
    /// Players there can be.
    public static let ports = 2

    private let s: OpaquePointer
    /// Its clocks, a second: they're what time's counted in.
    public let hz: Double
    public let refreshRate: Double

    /// A ROM, or a program's source, which is assembled.
    public init(path: String, setup: Setup = Setup()) throws {
        var error: UnsafeMutablePointer<CChar>?
        let json = String(decoding: try JSONSerialization.data(withJSONObject: setup.json.merging(["path": path]) { $1 }), as: UTF8.self)
        guard let made = gear_new(json, &error) else { throw GearError(Self.take(error) ?? "The console couldn’t start.") }
        s = made
        hz = gear_hz(made)
        refreshRate = gear_refresh_rate(made)
    }

    deinit { gear_free(s) }

    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { gear_string_free(p) }
        return String(cString: p)
    }

    public func run(clocks: UInt64) -> Stop { Stop(rawValue: gear_run(s, clocks)) ?? .ran }
    public var now: UInt64 { gear_now(s) }
    /// The program's stopped for good, or it's running where there's nothing.
    public var isCrashed: Bool { gear_crashed(s) }

    public func picture() -> Picture {
        var p = Picture(), w: UInt32 = 0, h: UInt32 = 0
        guard let px = gear_frame(s, &w, &h, &p.number), w > 0, h > 0 else { return p }
        p.isPAL = refreshRate < 55
        p.width = Int(w); p.height = Int(h)
        p.pixels = Array(UnsafeBufferPointer(start: px, count: p.width * p.height))
        return p
    }

    /// Video memory as a picture: "tiles", "map", "sprites", "sprite", "palette" or "screen".
    public func picture(of what: String, _ arguments: JSON = [:]) -> (width: Int, height: Int, pixels: [UInt32])? {
        guard let json = try? JSONSerialization.data(withJSONObject: arguments) else { return nil }
        var w: UInt32 = 0, h: UInt32 = 0, n = 0
        guard let p = gear_picture(s, what, String(decoding: json, as: UTF8.self), &w, &h, &n) else { return nil }
        defer { gear_bytes_free(p, n) }
        let px = [UInt32](unsafeUninitializedCapacity: n / 4) { b, count in
            memcpy(b.baseAddress!, p, n / 4 * 4)
            count = n / 4
        }
        return (Int(w), Int(h), px)
    }

    /// 48 kHz, left and right.
    public func takeAudio(_ buffer: inout [Int16]) -> Int {
        buffer.withUnsafeMutableBufferPointer { gear_audio(s, $0.baseAddress, $0.count) }
    }

    public func input(port: Int, _ p: PadState) {
        gear_input(s, UInt32(port), p.kind.rawValue, p.buttons.rawValue, Int16(clamping: p.x), Int16(clamping: p.y))
    }

    // MARK: Commands

    private static func command(_ s: OpaquePointer?, _ name: String, _ arguments: JSON) throws -> Any {
        let json = try JSONSerialization.data(withJSONObject: arguments)
        let reply = take(gear_command(s, name, String(decoding: json, as: UTF8.self))) ?? "{}"
        let r = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? JSON ?? [:]
        if let e = r["error"] as? String { throw GearError(e) }
        return r["ok"] ?? NSNull()
    }

    @discardableResult
    public func command(_ name: String, _ arguments: JSON = [:]) throws -> Any { try Self.command(s, name, arguments) }
    public func object(_ name: String, _ arguments: JSON = [:]) -> JSON { (try? command(name, arguments)) as? JSON ?? [:] }
    public func list(_ name: String, _ arguments: JSON = [:]) -> [JSON] { (try? command(name, arguments)) as? [JSON] ?? [] }
    /// The few commands that don't need a console: "look", "build", "bios", "buttons".
    @discardableResult
    public static func command(_ name: String, _ arguments: JSON = [:]) throws -> Any { try command(nil, name, arguments) }

    /// Memory as the processor sees it, but without setting anything off.
    public func peek(_ address: UInt32, _ count: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        gear_peek(s, address, &b, count)
        return b
    }
    @discardableResult
    public func poke(_ address: UInt32, _ bytes: [UInt8]) -> Bool { gear_poke(s, address, bytes, bytes.count) }

    /// Somewhere in memory as people write it: a bank and an address, or whatever other text the core has for it.
    public static func hex(_ v: Any?) -> String {
        let n = UInt32(truncatingIfNeeded: (v as? NSNumber)?.int64Value ?? 0)
        guard n >> 27 == 1 else { return String(format: "$%04X", n) }
        let at = n & 0xFF_FFFF, logical = (n >> 24 & 7) << 13 | at & 0x1FFF
        let half = at & 0x2000 == logical & 0x2000 ? "" : at & 0x2000 != 0 ? "+" : "-"
        // (The core's `place` is the same.)
        switch at >> 20 {
        case 0...3: return String(format: "%02X%@:%04X", at >> 14, half, logical)
        case 4: return String(format: "S%X%@:%04X", at >> 14 & 63, half, logical)
        case 5: return String(format: "$%04X", logical)
        case 6: return String(format: "BIOS%X%@:%04X", at >> 14 & 63, half, logical)
        default: return at >> 16 & 15 == 1 ? String(format: "port $%02X", at & 0xFF) : String(format: "$%04X", at & 0xFFFF)
        }
    }

    // MARK: States, and what's kept

    private func data(_ get: (UnsafeMutablePointer<Int>) -> UnsafeMutablePointer<UInt8>?) -> Data {
        var n = 0
        guard let p = get(&n) else { return Data() }
        defer { gear_bytes_free(p, n) }
        return Data(bytes: p, count: n)
    }
    public func saveState() -> Data { data { gear_save_state(s, $0) } }
    public func loadState(_ d: Data) throws {
        let e = d.withUnsafeBytes { gear_load_state(s, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        if let e = Self.take(e) { throw GearError(e) }
    }
    /// What the cartridge has kept: empty if nothing has been.
    public var ram: Data { data { gear_ram(s, $0) } }
    @discardableResult
    public func loadRAM(_ d: Data) -> Bool {
        d.withUnsafeBytes { gear_load_ram(s, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }

    public func thumbnail(_ index: Int) -> (at: UInt64, pixels: [UInt32]) {
        var p = [UInt32](repeating: 0, count: Self.thumbnailSize.width * Self.thumbnailSize.height)
        return (gear_thumbnail(s, index, &p), p)
    }
}
