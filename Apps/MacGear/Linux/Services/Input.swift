import GearKit
import CGtk
import CSDL3
import Foundation
import Observation

/// The keyboard and the computer's game controllers (through SDL), as the console's two pads; and the mouse, as what isn't one.
@MainActor @Observable
final class InputCenter {
    static let shared = InputCenter()
    @ObservationIgnored private var keys: Set<UInt16> = []
    @ObservationIgnored private weak var host: EmulatorHost?
    @ObservationIgnored private var pads: [(id: SDL_JoystickID, pad: OpaquePointer)] = []
    /// What the controllers call themselves.
    private(set) var names: [String] = []

    @ObservationIgnored private var mouseDown = false
    /// Where the mouse is over the picture, from 0 to 1 each way; or nil, off it.
    @ObservationIgnored private var pointer: CGPoint?
    /// How far round the paddle is.
    @ObservationIgnored private var turn = 128.0
    @ObservationIgnored private var turning: Timer?

    private init() {
        guard SDL.controllers else { return }
        // SDL's events, looked for often enough for a controller.
        g_timeout_add(8, { _ in MainActor.assumeIsolated { InputCenter.shared.look() }; return 1 }, nil)
    }

    private func look() {
        var e = SDL_Event(), changed = false
        while SDL_PollEvent(&e) {
            switch SDL_EventType(rawValue: e.type) {
            case SDL_EVENT_GAMEPAD_ADDED:
                if let p = SDL_OpenGamepad(e.gdevice.which) { pads.append((e.gdevice.which, p)) }
                refresh()
            case SDL_EVENT_GAMEPAD_REMOVED:
                if let i = pads.firstIndex(where: { $0.id == e.gdevice.which }) { SDL_CloseGamepad(pads.remove(at: i).pad) }
                refresh()
            case SDL_EVENT_GAMEPAD_AXIS_MOTION, SDL_EVENT_GAMEPAD_BUTTON_DOWN, SDL_EVENT_GAMEPAD_BUTTON_UP: changed = true
            default: break
            }
        }
        if changed { update() }
    }
    private func refresh() {
        names = pads.map { SDL_GetGamepadName($0.pad).map { String(cString: $0) } ?? "Controller" }
        update()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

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
                if pads.indices.contains(n) {
                    let x = axis(pads[n].pad, SDL_GAMEPAD_AXIS_LEFTX)
                    p.buttons.formUnion(read(pads[n].pad))
                    if p.kind == .paddle, abs(x) > 0.15 { turn = (x + 1) * 127.5 }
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

    private func axis(_ p: OpaquePointer, _ a: SDL_GamepadAxis) -> Double {
        let v = Double(SDL_GetGamepadAxis(p, a)) / 32767
        return abs(v) < 0.12 ? 0 : max(-1, v)
    }
    private func read(_ p: OpaquePointer) -> PadButtons {
        // By where they are, and not what they're called. 1's on the left of 2; and the others are the same two again, whichever fall under the thumb.
        let buttons: [(SDL_GamepadButton, PadButtons)] = [
            (SDL_GAMEPAD_BUTTON_SOUTH, .one), (SDL_GAMEPAD_BUTTON_EAST, .two), (SDL_GAMEPAD_BUTTON_WEST, .one), (SDL_GAMEPAD_BUTTON_NORTH, .two),
            (SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, .one), (SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, .two), (SDL_GAMEPAD_BUTTON_START, .start), (SDL_GAMEPAD_BUTTON_BACK, .start),
            (SDL_GAMEPAD_BUTTON_DPAD_UP, .up), (SDL_GAMEPAD_BUTTON_DPAD_DOWN, .down), (SDL_GAMEPAD_BUTTON_DPAD_LEFT, .left), (SDL_GAMEPAD_BUTTON_DPAD_RIGHT, .right),
        ]
        var held: PadButtons = []
        for (b, x) in buttons where SDL_GetGamepadButton(p, b) { held.insert(x) }
        let x = axis(p, SDL_GAMEPAD_AXIS_LEFTX), y = axis(p, SDL_GAMEPAD_AXIS_LEFTY)
        if x < -0.5 { held.insert(.left) }
        if x > 0.5 { held.insert(.right) }
        if y < -0.5 { held.insert(.up) }
        if y > 0.5 { held.insert(.down) }
        return held
    }
}
