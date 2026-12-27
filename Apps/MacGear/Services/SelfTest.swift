import AppKit
import GearKit
import SwiftUI

/// With MACGEAR_SELFTEST set to a folder, the app goes through its own
/// windows with the programs that come with it, saves a picture of each
/// there, writes results.txt, and quits. Its settings and files are its own.
@MainActor
enum SelfTest {
    private static var lines: [String] = []
    private static var folder: URL { AppSettings.selfTestFolder! }

    private static func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "pass" : "FAIL")  \(what)\(detail.isEmpty ? "" : "  (\(detail))")")
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func until(_ s: Double, _ f: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if f() { return true }; await wait(0.05) }
        return f()
    }
    private static func shoot(_ id: Windows.ID, as name: String? = nil) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }), let v = w.contentView?.superview ?? w.contentView,
              let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return check("window \(id.rawValue)", false) }
        v.cacheDisplay(in: v.bounds, to: r)
        // Metal's picture isn't in that, so it's drawn again where it goes.
        if id == .console, Machine.shared.isOn, let tv = television(in: v), let i = Machine.shared.renderer?.image(width: Int(tv.bounds.width * 2), height: Int(tv.bounds.height * 2)) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            var f = tv.convert(tv.safeAreaRect, to: v)
            if v.isFlipped { f.origin.y = v.bounds.height - f.maxY }
            NSGraphicsContext.current?.cgContext.draw(i, in: f)
            NSGraphicsContext.restoreGraphicsState()
        }
        try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name ?? id.rawValue).png"))
        check("window \(name ?? id.rawValue)", true, "\(Int(w.frame.width))x\(Int(w.frame.height))")
    }

    private static func television(in v: NSView) -> ConsoleMTKView? {
        v as? ConsoleMTKView ?? v.subviews.lazy.compactMap { television(in: $0) }.first
    }

    static func start() {
        Task {
            await run()
            check("finished", true)
            NSApp.terminate(nil)
        }
    }

    private static func run() async {
        await wait(1.5)
        let m = Machine.shared
        check("opens", NSApp.windows.contains { $0.isVisible }, NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") \($0.isVisible)" }.joined(separator: ", "))
        shoot(.welcome)
        guard let minnow = Included.all[0].url, let train = Included.all[1].url, let clay = Included.all[2].url, let hello = Included.all[3].url else { return check("the programs that come with it", false) }
        Windows.open(.console)
        await wait(1)
        check("nothing's in it", !m.isOn)
        shoot(.console, as: "console-empty")

        m.open(train)
        check("no error opening", m.error == nil, m.error ?? "")
        check("switched on", m.isOn)
        guard let h = m.host else { return }
        check("runs", await until(5) { Double(h.published.now) > h.hz })
        await wait(3)
        check("at the right speed", abs(h.published.speed - 1) < 0.05, "\(h.published.speed)")
        m.toggleSpeed()
        await wait(2)
        check("full speed is faster", h.published.speed > 2, "\(h.published.speed)")
        m.toggleSpeed()
        check("a picture", Set(h.published.picture.pixels).count > 8, "\(Set(h.published.picture.pixels).count) colours")
        check("and it's what's in the window", Set(shown()).count > 8)
        if let i = m.renderer?.image(width: 960, height: 720), let png = i.png { try? png.write(to: folder.appendingPathComponent("television.png")) }
        shoot(.console)

        // Input reaches it.
        let pads = { () async -> [JSON] in ((try? await h.answer { $0.object("hardware")["pads"] as? [JSON] }) ?? nil) ?? [] }
        _ = InputCenter.shared.key(6, down: true)
        await wait(0.2)
        var held = await pads().first?["buttons"] as? [String] ?? []
        check("a key is a button", held == ["1"], held.joined(separator: ","))
        InputCenter.shared.releaseKeys()
        m.aiming = true
        InputCenter.shared.mouse(at: CGPoint(x: 0.5, y: 0.25), down: true)
        await wait(0.2)
        let one = await pads().first ?? [:]
        held = one["buttons"] as? [String] ?? []
        check("the mouse can be a Light Phaser", one["kind"] as? String == "phaser" && held == ["1"] && one["x"] as? Int == 128 && one["y"] as? Int == 48, "\(one)")
        m.aiming = nil
        AppSettings.shared.ports[1] = .paddle
        InputCenter.shared.mouse(at: CGPoint(x: 1, y: 0.25), down: false)
        await wait(0.2)
        let two = await pads().last ?? [:]
        check("and a paddle", two["kind"] as? String == "paddle" && two["x"] as? Int == 255, "\(two)")
        InputCenter.shared.releaseKeys()
        AppSettings.shared.ports[1] = .pad
        InputCenter.shared.update()

        m.pause()
        await wait(0.1)
        let at = h.published.now
        await wait(0.3)
        check("pauses", h.published.now == at)
        m.quickSave()
        check("saves a state", FileManager.default.fileExists(atPath: m.quickURL(1).path), m.error ?? "")
        m.resume()
        await wait(1)
        m.pause()
        m.quickLoad()
        await wait(0.2)
        check("loads a state", h.published.now == at, "\(h.published.now) and \(at)")
        m.resume()
        await wait(2)
        let before = h.published.now
        m.rewind(1)
        await wait(0.1)
        check("rewinds", h.published.now < before)
        m.showingTimeline = true
        await wait(1)
        check("the timeline holds it still", m.paused)
        m.showingTimeline = false
        m.resume()

        m.toggleRecording()
        await wait(1.5)
        let movie = m.recording
        m.toggleRecording()
        await wait(1.5)
        let size = movie.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        check("records a movie", size > 10_000, "\(size) bytes")
        m.screenshot()
        check("no error so far", m.error == nil, m.error ?? "")

        await debugger()

        // The windows that look inside go on to the next game too.
        for w in [Windows.ID.video, .chips, .debugger] { Windows.open(w) }
        var stuck = "", waiting = "", television = "", debugging = ""
        for i in 1...10 {
            let u = i % 2 == 1 ? minnow : train, old = m.host
            m.open(u)
            // The last one doesn't leave anybody waiting.
            var refused = false
            Task { do { _ = try await old?.answer { $0.now } } catch { refused = true } }
            if !(await until(2) { refused }) { waiting += " \(i)" }
            if !(await until(2) { m.host != nil && VideoView.answered === m.host }) { stuck += " \(i)" }
            if !(await until(2) { m.host != nil && m.renderer?.drawn === m.host }) { television += " \(i)" }
            if !(await until(2) { m.debugger.answered === m.host }) { debugging += " \(i)" }
            await wait(0.02 * Double(i % 7))
        }
        check("the television goes on to the next game", television.isEmpty, television)
        check("a console that's been switched off says so", waiting.isEmpty, waiting)
        check("so does video memory", stuck.isEmpty, stuck)
        check("and the debugger", debugging.isEmpty, debugging)
        for w in [Windows.ID.debugger, .video, .chips] { Windows.dismiss?(id: w.rawValue) }

        // The others, and what one keeps.
        m.open(clay)
        check("another game", m.isOn && m.cartridge?.url == clay && m.error == nil, m.error ?? "")
        check("which is for the Light Phaser", InputCenter.shared.isAiming)
        // Pulling the trigger starts it.
        await wait(1)
        InputCenter.shared.mouse(at: CGPoint(x: 0.4, y: 0.4), down: true)
        await wait(0.15)
        InputCenter.shared.mouse(at: CGPoint(x: 0.4, y: 0.4), down: false)
        await wait(2)
        let begun = await value("b[Playing_]")
        check("and its trigger works", begun != 0)
        check("is what's in the window", m.title == "Clay", m.title)
        shoot(.console, as: "console-clay")
        m.open(hello)
        await wait(2)
        shoot(.console, as: "console-sg1000")
        await tabs([("video Map SG-1000", AnyView(VideoView(tab: .maps))), ("video Tiles SG-1000", AnyView(VideoView(tab: .tiles))), ("video Sprites SG-1000", AnyView(VideoView(tab: .sprites))), ("video Colours SG-1000", AnyView(VideoView(tab: .colours)))])
        m.open(minnow)
        await wait(2.5)
        check("it's a Game Gear now", m.host?.published.picture.isLCD == true && !InputCenter.shared.isAiming)
        shoot(.console, as: "console-game")
        // Playing it: a good score, the last life, and nothing done to save it.
        let sav = m.ramURL(minnow)
        _ = InputCenter.shared.key(36, down: true)
        await wait(0.3)
        InputCenter.shared.releaseKeys()
        let playing = await value("b[Playing_]")
        check("a game begins", playing != 0)
        await wait(1.5)
        shoot(.console, as: "console-play")
        await wait(0.5)
        for (n, v) in [("Score", 0x70), ("Score+1", 0x43), ("Score+2", 0), ("Lives", 1), ("Safe", 0), ("Size", 0)] { m.host?.send { _ = try? $0.command("poke", ["address": n, "value": v, "size": 1]) } }
        m.toggleSpeed()
        check("what it saves is written", await until(20) { (try? Data(contentsOf: sav))?.range(of: Data("MINW".utf8)) != nil }, sav.lastPathComponent)
        m.toggleSpeed()
        m.switchOff()
        m.open(minnow)
        await wait(1)
        let best = await value("w[Best]")
        check("and is there next time", best >= 0x4370 && best < 0x5000, String(best, radix: 16))
        Windows.open(.cartridge)
        await wait(0.6)
        shoot(.cartridge)
        await tabs([("video Colours Game Gear", AnyView(VideoView(tab: .colours))), ("video Map Game Gear", AnyView(VideoView(tab: .maps)))])

        // Closing the window switches off; and the next one's drawn.
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Windows.ID.console.rawValue) == true && $0.isVisible }?.performClose(nil)
        check("closing the window switches off", await until(3) { !m.isOn })
        await wait(0.5)
        m.open(train, resume: true)
        await wait(1.5)
        check("resumes where it was", Double(m.host?.published.now ?? 0) > 10 * h.hz, "\(Double(m.host?.published.now ?? 0) / h.hz) s")
        let resumed = m.host?.published.now ?? 0
        check("and goes on from there", await until(1.5) { Double(m.host?.published.now ?? 0) > Double(resumed) + 0.5 * h.hz })
        check("and the window's drawn again", m.renderer?.drawn === m.host)
        // Again, with another: what's on the screen is what's in the console.
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Windows.ID.console.rawValue) == true && $0.isVisible }?.performClose(nil)
        _ = await until(3) { !m.isOn }
        await wait(0.5)
        m.open(minnow)
        check("and with another game", await until(3) { m.host != nil && m.renderer?.drawn === m.host })
        m.open(train)
        await wait(0.5)

        // What it won't take.
        let bad = folder.appendingPathComponent("Bad.gg")
        try? Data(count: 100).write(to: bad)
        m.open(bad)
        check("a file that isn't one is turned down", m.error != nil && m.cartridge?.url == train, m.error ?? "")
        m.error = nil

        // The library.
        let rom = folder.appendingPathComponent("Gear Test (Japan) [!].gg")
        _ = try? Gear.command("build", ["path": minnow.path, "to": rom.path])
        let n = await GameLibrary.shared.add([folder])
        check("the library finds games in a folder", n == 1 && GameLibrary.shared.games.first?.title == "Gear Test", GameLibrary.shared.games.map(\.title).joined(separator: ", "))
        for w in [Windows.ID.library, .agentSetup, .agentLog, .whatsNew] {
            Windows.open(w)
            await wait(1)
            shoot(w)
        }
        await tabs([GameLibraryView.Shelf.included, .classics].map { ("library \($0.rawValue)", AnyView(GameLibraryView(shelf: $0))) })
        check("no error at the end", m.error == nil, m.error ?? "")
        m.switchOff()
        check("switches off", !m.isOn)
    }

    private static func value(_ expression: String) async -> Int {
        (try? await Machine.shared.host?.answer { $0.object("evaluate", ["expression": expression])["value"] as? Int }) ?? 0
    }

    /// The window's picture, small.
    private static func shown() -> [UInt32] {
        guard let d = Machine.shared.renderer?.image(width: 320, height: 240)?.dataProvider?.data as Data? else { return [] }
        return d.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
    }

    private static func press(_ code: UInt16, _ character: Int, shift: Bool = false, in id: Windows.ID) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }) else { return check("there's a window for the key", false, id.rawValue) }
        if !w.isKeyWindow { w.makeKeyAndOrderFront(nil) }
        let c = String(UnicodeScalar(UInt32(character))!)
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.function, .shift] : .function, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
    }

    private static func debugger() async {
        let m = Machine.shared, d = m.debugger
        Windows.open(.debugger)
        await wait(1)
        m.pause()
        await wait(0.4)
        let pc = d.pc
        check("the debugger has code", d.lines.count > 10 && d.lines.contains { $0.current }, "\(d.lines.count) lines")
        check("with its source", d.lines.contains { $0.file?.hasSuffix(".asm") == true || $0.file?.hasSuffix(".inc") == true })
        check("and registers", d.main.count == 8 && d.alternate.count == 4 && d.banks.count > 3 && d.flags.count == 8, d.flags)
        d.step("into")
        check("steps", await until(2) { m.paused && d.pc != pc }, hexa(d.pc))
        let next = d.pc
        await wait(0.3)
        d.goBack("back")
        check("steps back", await until(2) { d.pc == pc }, "\(hexa(d.pc)) and \(hexa(pc))")
        await wait(0.3)
        // By their keys, which only differ by Shift. (Menus are off, and so are their keys, unless the app can come to the front: not with the screen locked.)
        NSApp.activate()
        await wait(0.3)
        // (It's often in a loop of two instructions, where the one before is the one after: so by the time as well.)
        let then = m.host?.published.now ?? 0
        press(98, NSF7FunctionKey, in: .debugger)
        check("F7 steps into", await until(2) { m.paused && d.pc == next && m.host?.published.now ?? 0 > then }, "\(hexa(d.pc)) and \(hexa(next)), \(NSApp.isActive ? "in front" : "not in front")")
        await wait(0.3)
        press(98, NSF7FunctionKey, shift: true, in: .debugger)
        check("and ⇧F7 back", await until(2) { m.paused && d.pc == pc && m.host?.published.now == then }, "\(hexa(d.pc)) and \(hexa(pc))")
        await wait(0.3)
        d.run("add_breakpoint", ["kind": "interrupt", "source": "line"])
        m.resume()
        check("stops at a breakpoint", await until(2) { m.paused && m.stopReason != nil && d.breakpoints.first?.hits ?? 0 > 0 }, m.stopReason ?? "")
        await wait(0.4)
        shoot(.debugger)
        d.run("delete_breakpoint", ["all": true])
        check("it has memories to look at", d.spaces.count == 6, d.spaces.map(\.id).joined(separator: ", "))
        for s in d.spaces {
            d.space = s.id
            check("memory: \(s.name)", await until(1) { !d.memory.isEmpty })
        }
        d.space = "cpu"
        // A place in a bank is somewhere whether the processor sees it or not.
        d.go("01:BFF8") { d.memoryTop = $0 & ~15 }
        check("and a bank's own", await until(1) { d.memoryTop == 0xD00_7FF0 && !d.memory.isEmpty }, hexa(d.memoryTop))
        d.memoryTop = 0xC000
        await wait(0.4)
        check("no debugger errors", d.error == nil, d.error ?? "")
        m.resume()
        for w in [Windows.ID.video, .chips] {
            Windows.open(w)
            await wait(1.2)
            shoot(w)
        }
        // The other tabs, in windows of their own.
        await tabs(VideoView.Tab.allCases.map { ("video \($0.rawValue)", AnyView(VideoView(tab: $0))) } + ChipsWindow.Tab.allCases.map { ("hardware \($0.rawValue)", AnyView(ChipsWindow(tab: $0))) })
        let colours = { Set(m.host?.published.picture.pixels ?? []).count }, all = colours()
        await tabs([("settings", AnyView(SettingsView())), ("settings Picture", AnyView(PictureSettings())), ("settings Controllers", AnyView(ControllerSettings())), ("settings BIOS", AnyView(BIOSSettings()))])
        m.hide(layers: 3)
        await wait(0.3)
        let few = colours()
        check("layers can be hidden", few < all && few == 1, "\(all) colours, then \(few)")
        m.hide(layers: 0)
        for w in [Windows.ID.debugger, .video, .chips] { Windows.dismiss?(id: w.rawValue) }
        await wait(0.3)
    }

    private static func tabs(_ l: [(String, AnyView)]) async {
        for (name, view) in l {
            let w = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1040, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: view.frame(width: 1040, height: 700).background(Color(nsColor: .windowBackgroundColor)))
            w.orderFront(nil)
            await wait(0.8)
            if let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
            }
            w.close()
        }
    }
}
