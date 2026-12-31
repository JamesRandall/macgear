import GearKit
import Foundation
#if os(macOS)
import Carbon.HIToolbox
#endif

/// What a key does.
enum KeyAction: String, CaseIterable, Identifiable, Codable {
    case up, down, left, right, one = "1", two = "2", start
    var id: String { rawValue }
    var button: PadButtons { PadButtons(name: rawValue)! }
    var name: String {
        switch self {
        case .up, .down, .left, .right: "D-pad \(rawValue)"
        case .start: "Start, or Pause"
        default: "Button \(rawValue)"
        }
    }

    static let standard: [UInt16: KeyAction] = {
        let l: [(Int, KeyAction)] = [
            (kVK_UpArrow, .up), (kVK_DownArrow, .down), (kVK_LeftArrow, .left), (kVK_RightArrow, .right), (kVK_ANSI_Z, .one), (kVK_ANSI_X, .two), (kVK_Return, .start),
        ]
        return Dictionary(uniqueKeysWithValues: l.map { (UInt16($0.0), $0.1) })
    }()

    static func load() -> [UInt16: KeyAction] {
        guard let d = AppSettings.store.data(forKey: "keyMap"), let m = try? JSONDecoder().decode([UInt16: KeyAction].self, from: d) else { return standard }
        return m
    }
    static func save(_ m: [UInt16: KeyAction]) { AppSettings.store.set(try? JSONEncoder().encode(m), forKey: "keyMap") }
}
