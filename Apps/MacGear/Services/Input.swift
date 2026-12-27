import AppKit
import Carbon.HIToolbox
import GameController
import GearKit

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

    static func keyName(_ code: UInt16) -> String {
        let named: [Int: String] = [
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "Return", kVK_Space: "Space", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_Escape: "Esc", kVK_Shift: "Shift", kVK_RightShift: "Right Shift", kVK_Control: "Control", kVK_Option: "Option",
            kVK_RightOption: "Right Option", kVK_ANSI_KeypadEnter: "Enter",
        ]
        if let n = named[Int(code)] { return n }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes {
            _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased()
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Key \(code)" : s
    }
}

/// The keyboard and the Mac's game controllers, as the console's two pads; and the mouse, as what isn't one.
@MainActor
final class InputCenter {
    static let shared = InputCenter()
    private var keys: Set<UInt16> = []
    private weak var host: EmulatorHost?
    private(set) var controllers: [GCController] = []
    private var mouseDown = false
    /// Where the mouse is over the picture, from 0 to 1 each way; or nil, off it.
    private var pointer: CGPoint?
    /// How far round the paddle is.
    private var turn = 128.0
    private var turning: Timer?

    private init() {
        for n in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { InputCenter.shared.refresh() } }
        }
        refresh()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    private func refresh() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        for c in controllers {
            c.extendedGamepad?.valueChangedHandler = { _, _ in MainActor.assumeIsolated { InputCenter.shared.update() } }
        }
        update()
    }

    func key(_ code: UInt16, down: Bool) -> Bool {
        guard AppSettings.shared.keyMap[code] != nil else { return false }
        if down { keys.insert(code) } else { keys.remove(code) }
        update()
        return true
    }
    func releaseKeys() { keys.removeAll(); mouseDown = false; update() }

    /// What's really in a port: some games are for something in particular.
    func device(_ port: Int) -> PortDevice {
        let m = Machine.shared
        guard !m.isHandheld else { return port == 0 ? .pad : .none }
        if port == 0, let p = m.aiming { return p ? .phaser : .pad }
        let d = AppSettings.shared.ports[port]
        return port == 0 && d == .pad && m.wantsPaddle ? .paddle : d
    }
    // The mouse, for whichever port has something it can work.
    var usesMouse: Bool { [device(0), device(1)].contains { $0 == .phaser || $0 == .paddle } }
    var isAiming: Bool { [device(0), device(1)].contains(.phaser) }
    func mouse(at p: CGPoint?, down: Bool? = nil) {
        if let p, p.x >= 0, p.x <= 1, isTurning { turn = p.x * 255 }
        pointer = p
        if let down { mouseDown = down }
        update()
    }
    private var isTurning: Bool { [device(0), device(1)].contains(.paddle) }

    func update() {
        // The first controller's for the first port with a pad in, along with the keyboard.
        var n = 0
        let s = AppSettings.shared, picture = host?.published.picture
        for port in s.ports.indices {
            var p = PadState(kind: device(port))
            switch p.kind {
            case .none: break
            case .pad, .paddle:
                if n == 0 { for k in keys { if let a = s.keyMap[k] { p.buttons.insert(a.button) } } }
                if controllers.indices.contains(n), let g = controllers[n].extendedGamepad {
                    read(g, &p)
                    if p.kind == .paddle, abs(g.leftThumbstick.xAxis.value) > 0.15 { turn = Double(g.leftThumbstick.xAxis.value + 1) * 127.5 }
                }
                if p.kind == .paddle {
                    if mouseDown { p.buttons.insert(.one) }
                    turnByKeys(p.buttons)
                    p.x = Int(turn)
                }
                n += 1
            case .phaser:
                // (Its trigger's the mouse's button, or the key for 1; and Pause is still on the console.)
                if mouseDown || keys.contains(where: { s.keyMap[$0] == .one }) { p.buttons.insert(.one) }
                if keys.contains(where: { s.keyMap[$0] == .start }) { p.buttons.insert(.start) }
                (p.x, p.y) = (-1, -1)
                if let q = pointer, q.x >= 0, q.x < 1, q.y >= 0, q.y < 1 { (p.x, p.y) = (Int(q.x * 256), Int(q.y * Double(picture?.height ?? 192))) }
            }
            host?.setInput(port, p)
        }
    }
    /// A paddle's turned by the arrows too, for as long as they're held.
    private func turnByKeys(_ b: PadButtons) {
        let way = (b.contains(.right) ? 1.0 : 0) - (b.contains(.left) ? 1.0 : 0)
        if way == 0 { turning?.invalidate(); turning = nil; return }
        guard turning == nil else { return }
        turning = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                let i = InputCenter.shared
                let held = i.keys.compactMap { AppSettings.shared.keyMap[$0] }
                let way = (held.contains(.right) ? 1.0 : 0) - (held.contains(.left) ? 1.0 : 0)
                i.turn = min(255, max(0, i.turn + way * 4))
                i.update()
            }
        }
    }

    private func read(_ g: GCExtendedGamepad, _ p: inout PadState) {
        // 1's on the left of 2; and the others are the same two again, whichever fall under the thumb.
        let buttons: [(GCControllerButtonInput?, PadButtons)] = [
            (g.buttonA, .one), (g.buttonB, .two), (g.buttonX, .one), (g.buttonY, .two), (g.leftShoulder, .one), (g.rightShoulder, .two),
            (g.buttonMenu, .start), (g.buttonOptions, .start), (g.dpad.up, .up), (g.dpad.down, .down), (g.dpad.left, .left), (g.dpad.right, .right),
        ]
        for (b, x) in buttons where b?.isPressed == true { p.buttons.insert(x) }
        let l = g.leftThumbstick
        if l.xAxis.value < -0.5 { p.buttons.insert(.left) }
        if l.xAxis.value > 0.5 { p.buttons.insert(.right) }
        if l.yAxis.value > 0.5 { p.buttons.insert(.up) }
        if l.yAxis.value < -0.5 { p.buttons.insert(.down) }
    }
}
