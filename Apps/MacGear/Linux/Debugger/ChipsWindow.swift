import GearKit
import CGtk
import Foundation

/// Everything inside: the picture and what changes on its way down, the
/// sound, and what the cartridge has where.
@MainActor
enum ChipsWindow {
    enum Tab: String, CaseIterable { case raster = "Raster", sound = "Sound", cartridge = "Cartridge", everything = "The Rest" }
    private static var m: Machine { .shared }
    private static var d: DebuggerModel { m.debugger }

    static func make() -> Window { make(.raster) }
    static func make(_ tab: Tab) -> Window {
        let tabs = Tabs([(Tab.raster.rawValue, RasterView().widget), (Tab.sound.rawValue, sound()), (Tab.cartridge.rawValue, cartridge()), (Tab.everything.rawValue, everything())], selected: Tab.allCases.firstIndex(of: tab)!)
        let title = WindowTitle("Hardware")
        let w = toolWindow("Hardware", 1040, 700, header: HeaderBar(title: title).start(tabs.group), tabs.stack)
        w.minimumSize(width: 820, height: 480)
        w.track { title.subtitle = m.isOn ? m.paused ? "Paused" : "Running" : "The console’s off"; tabs.stack.isEnabled = m.isOn }
        d.watchers += 1
        d.wantsHardware += 1
        d.refresh()
        w.onDestroy { d.watchers -= 1; d.wantsHardware -= 1 }
        return w
    }

    /// The hardware, whenever there's more of it.
    private static func follow(_ w: Widget, _ show: @escaping @MainActor (JSON) -> Void) { w.track { _ = d.hardwareNumber; show(d.hardware) } }
    private static func page(_ w: Widget) -> Widget { ScrolledWindow(w.margin(20)) }

    /// The debugger's, at its side.
    static func little() -> Widget {
        let a = FactsView(), b = FactsView()
        let box = Box(.vertical, spacing: 16) {
            Button("All the Hardware…").action("app.hardware").align(horizontal: GTK_ALIGN_START)
            a.box
            Box(.vertical, spacing: 5) { Label("Sound", style: "heading").xalign(0); voices(compact: true) }
            b.box
        }
        follow(box) { a.show(picture($0)); b.show(interrupts($0)) }
        box.onMap { d.wantsHardware += 1; d.refresh() }
        box.onUnmap { d.wantsHardware -= 1 }
        return ScrolledWindow(box.margin(14), horizontal: GTK_POLICY_NEVER)
    }
    private static func everything() -> Widget {
        let all = [FactsView(), FactsView()], b = Box(.horizontal, spacing: 40) { all.map { $0.box.align(vertical: GTK_ALIGN_START) } }.homogeneous()
        follow(b) { all[0].show(picture($0)); all[1].show(registers($0) + interrupts($0)) }
        return page(b)
    }

    // MARK: Facts

    static func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
    static func names(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
    static func yes(_ v: Any?) -> Bool { v as? Bool ?? false }

    static func picture(_ h: JSON) -> [Facts?] {
        let p = part(h, "picture"), c = part(h, "chip"), s = part(c, "status"), o = part(c, "port"), n = part(c, "counters"), sega = yes(c["mode4"])
        let at = { (k: String) in String(format: "$%04X", c[k] as? Int ?? 0) }
        return [Facts("The Picture", [("Size", "\(p["width"] ?? 0) × \(p["height"] ?? 0)"), ("Line, dot", "\(p["line"] ?? 0) of \(p["lines"] ?? 0), \(p["dot"] ?? 0)"), ("Frame", "\(p["frame"] ?? 0)"),
                                      ("Pictures a second", (p["refresh"] as? Double ?? 0).formatted(.number.precision(.fractionLength(2))))]),
                Facts(c["name"] as? String ?? "The Video Chip", [
                    ("Mode", c["mode"] as? String ?? ""), ("Showing", yes(c["on"]) ? "yes" : "nothing"), ("Names, sprites from", "\(at("names")), \(at("sprites"))"), ("Their patterns from", "\(at("patterns")), \(at("spritePatterns"))"),
                    ("Sprites are", (c["spriteSize"] as? [Int] ?? [8, 8]).map(String.init).joined(separator: " × ") + (yes(c["spritesDoubled"]) ? ", doubled" : "")),
                    sega ? ("Scrolled", (c["scroll"] as? [Int] ?? []).map(String.init).joined(separator: ", ")) : nil,
                    sega ? ("Held still, or hidden", names([("topStays", "top rows"), ("rightStays", "right columns"), ("leftHidden", "left column")].filter { yes(c[$0.0]) }.map(\.1))) : nil,
                    ("Counters", "V \(n["v"] ?? 0), H \(n["h"] ?? 0), lines to go \(n["line"] ?? 0)"),
                    ("It’s seen", names([("vblank", "the end of the picture"), ("overflow", "too many sprites"), ("collision", "a collision")].filter { yes(s[$0.0]) }.map(\.1))),
                    ("The port’s for", "\(o["for"] as? String ?? ""), at " + String(format: "$%04X", o["address"] as? Int ?? 0))])]
    }
    /// Every register, as it was last written.
    static func registers(_ h: JSON) -> [Facts?] {
        [Facts("Its Registers", (part(h, "chip")["registers"] as? [JSON] ?? []).enumerated().map { n, r in ("\(n)  \(r["name"] as? String ?? "")", String(format: "$%02X", r["value"] as? Int ?? 0)) })]
    }
    static func interrupts(_ h: JSON) -> [Facts?] {
        let i = part(h, "interrupts")
        return [Facts("Interrupts", [("The processor", "\(yes(i["on"]) ? "listening" : "not listening"), mode \(i["mode"] ?? 0)")]
                      + (i["list"] as? [JSON] ?? []).map { ($0["what"] as? String ?? "", "\(yes($0["enabled"]) ? "on" : "off")\(yes($0["asking"]) ? ", waiting" : "")") }),
                Facts("Controllers", (h["pads"] as? [JSON] ?? []).enumerated().map { n, p in
                    let kind = p["kind"] as? String ?? "", x = p["x"] as? Int ?? 0
                    return ("Player \(n + 1), \(["pad": "a pad", "phaser": "a Light Phaser", "paddle": "a paddle"][kind] ?? "nothing")",
                            kind == "phaser" ? x < 0 ? "off the screen" : "at \(x), \(p["y"] ?? 0)" : kind == "paddle" ? "at \(x)" : names(p["buttons"]))
                })]
    }

    // MARK: Switches

    static let layerNames = ["Background", "Sprites"]
    /// The background and the sprites, to take away and put back.
    static func layers() -> Widget {
        Box(.vertical, spacing: 5) {
            Label("Layers", style: "heading").xalign(0)
            Box(.horizontal, spacing: 5) {
                for (i, n) in layerNames.enumerated() {
                    let l = Label(n, style: "caption-heading"), b = Button(child: l) { m.hide(layers: m.hiddenLayers ^ 1 << i) }
                    b.track { let off = m.hiddenLayers >> i & 1 == 1; l.setStyle("off", off); b.tooltip(off ? "Draw the \(n.lowercased()) again" : "Don’t draw the \(n.lowercased())") }
                }
            }
        }
    }

    /// The four plain voices and the FM chip's, to look at and to silence.
    static func voices(compact: Bool) -> Widget {
        struct Voice { var name: String, n: Int, level: Double, muted: Bool }
        let row = Box(.horizontal, spacing: compact ? 3 : 8).homogeneous()
        var bars: [(area: DrawingArea, label: Label, button: Button)] = [], all: [Voice] = [], names: [String] = []
        follow(row) { h in
            all = (part(h, "sound")["voices"] as? [JSON] ?? []).map { v in
                Voice(name: v["name"] as? String ?? "", n: v["voice"] as? Int ?? 0, level: min(1, max(0, Double(v["level"] as? Int ?? 0) / 1023 * (yes(v["heard"]) ? 1 : 0.15))), muted: yes(v["muted"]))
            }
            let new = all.map(\.name)
            if new != names {
                names = new
                row.removeAll()
                bars = new.enumerated().map { i, name in
                    let area = DrawingArea(width: compact ? 12 : 24, height: compact ? 40 : 120) { c, w, h in
                        guard all.indices.contains(i) else { return }
                        c.color(0.5, 0.5, 0.5, 0.2); c.roundedRectangle(0, 0, w, h, radius: 4); c.fill()
                        let v = all[i], up = h * v.level
                        if up > 0 { c.paint(v.muted ? Paint(0.5, 0.5, 0.5) : v.n < 3 ? Look.blue : v.n == 3 || v.n > 12 ? Look.red : Look.green); c.roundedRectangle(0, h - up, w, up, radius: min(4, up / 2)); c.fill() }
                    }
                    let label = Label(compact ? String(name.last.map { $0.isNumber ? $0 : name.first! } ?? " ") : name, style: "caption-heading")
                    let b = Button(child: Box(.vertical, spacing: 3) { area; label }) { m.mute(voices: all.reduce(0) { $0 | ($1.muted ? 1 << $1.n : 0) } ^ 1 << all[i].n) }.style("flat").tooltip(name)
                    b.style("voice")
                    row.append(b)
                    return (area, label, b)
                }
            }
            for (i, b) in bars.enumerated() { b.area.queueDraw(); b.label.setStyle("off", all[i].muted); b.button.accessibleLabel(names[i] + (all[i].muted ? ", silenced" : "")) }
        }
        let about = compact ? "Click a voice to silence it." : "Three square waves and some noise; and, if there’s the FM sound, nine of its voices, or six and five drums. Click one to silence it."
        return Box(.vertical, spacing: 6) { Label(about, style: "caption", "dim-label").xalign(0).wrap(); row }
    }

    // MARK: Sound, and the cartridge

    private static func sound() -> Widget {
        let table = WordTable(), all = FactsView()
        let b = Box(.vertical, spacing: 18) {
            voices(compact: false)
            Box(.horizontal, spacing: 40) { table.grid; all.box.size(width: 260).align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START) }
        }
        follow(b) { h in
            let s = part(h, "sound")
            table.show([["Voice", "Now", "Playing", "Pitch", "Left, right"]] + (s["voices"] as? [JSON] ?? []).map { v in
                let kind = v["kind"] as? String ?? "", on = v["phase"] as? String == "on", side = v["volume"] as? [Int] ?? [0, 0], hz = v["hz"] as? Double ?? 0
                return [v["name"] as? String ?? "", on ? yes(v["heard"]) ? "on" : "on, but not heard" : "off", ["square": "a square wave", "noise": "noise", "buzz": "a buzz", "drum": "a drum"][kind] ?? kind,
                        hz > 0 && on ? "\(Int(hz)) Hz" : "", "\(side[0]), \(side[1])"]
            })
            all.show([Facts("All Together", [("The plain voices", yes(s["psg"]) ? "heard" : "not heard"), ("The FM sound", !yes(s["fmFitted"]) ? "not there" : yes(s["fm"]) ? yes(s["drums"]) ? "heard, with drums" : "heard" : "not heard"),
                                             ("Left and right", String(format: "$%02X", s["stereo"] as? Int ?? 0xFF))])])
        }
        return page(b)
    }

    /// Which part of the ROM's where, and what the cartridge was last told.
    private static func cartridge() -> Widget {
        struct Bank: Equatable { var from: Int, size: Int, what: String, text: String }
        let facts = FactsView(), each = 66.0
        var banks: [Bank] = []
        weak var me: DrawingArea?
        let map = DrawingArea(width: 380, height: 40) { c, w, _ in
            guard let me else { return }
            let bold = "Monospace Bold 11", plain = "Sans 11"
            var y = 0.0
            for b in banks {
                let h = Double(b.size) / 0x4000 * each, hue = b.what == "Cartridge" ? Look.blue : b.what.contains("emory") ? Look.green : Look.red
                c.roundedRectangle(0.5, y + 0.5, w - 1, h - 1, radius: 8)
                c.paint(hue, 0.22); c.fillPreserve()
                c.paint(hue, 0.6); c.stroke()
                let text = c.measure(b.text, font: bold), what = c.measure(b.what, font: plain)
                c.foreground(of: me, alpha: 0.6); c.text(String(format: "$%04X–%04X", b.from, b.from + b.size - 1), x: 14, y: y + (h - text.height) / 2, font: "Monospace 11")
                c.foreground(of: me); c.text(b.text, x: w - 14 - text.width, y: y + (h - text.height) / 2, font: bold)
                c.text(b.what, x: w - 22 - text.width - what.width, y: y + (h - what.height) / 2, font: plain)
                y += h + 8
            }
        }.align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START)
        me = map
        let b = Box(.horizontal, spacing: 40) {
            Box(.vertical, spacing: 8) { Label("What the Processor Sees", style: "heading").xalign(0); map }
            facts.box.size(width: 300).align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START)
        }
        follow(b) { h in
            let m = part(h, "mapper"), new = (m["banks"] as? [JSON] ?? []).map { Bank(from: $0["from"] as? Int ?? 0, size: $0["size"] as? Int ?? 0x4000, what: $0["what"] as? String ?? "", text: $0["text"] as? String ?? "") }
            if new != banks {
                banks = new
                map.contentSize(height: Int32(new.reduce(0) { $0 + Double($1.size) / 0x4000 * each + 8 }))
                map.accessibleLabel(new.map { String(format: "$%04X", $0.from) + " \($0.what) \($0.text)" }.joined(separator: ", "))
                map.queueDraw()
            }
            facts.show([Facts("The Cartridge", [("Mapper", m["name"] as? String ?? ""), ("Its registers", (m["registers"] as? [Int] ?? []).map { String(format: "%02X", $0) }.joined(separator: " ")), ("Port $3E", String(format: "$%02X", m["control"] as? Int ?? 0))])])
        }
        return page(b)
    }
}

/// What a write to the picture's chip changes.
private enum WriteKind: String, CaseIterable {
    case colour = "Colours", scroll = "Scrolling", mode = "Control", memory = "Memory", other = "The rest"
    init(_ r: Int) {
        self = switch r {
        case 0x21: .colour
        case 8, 9: .scroll
        case 0, 1, 10: .mode
        case 0x20: .memory
        default: .other
        }
    }
    var paint: Paint { switch self { case .colour: Paint(1, 0.84, 0.1); case .scroll: Ink.cyan; case .mode: Paint(0.3, 0.85, 0.4); case .memory: Paint(1, 0.6, 0.1); case .other: Paint(1, 1, 1) } }
}

/// The last frame, with a dot wherever a register was written.
@MainActor
private final class RasterView {
    struct Write: Equatable, Sendable { var line: Int, dot: Int, x: Int, y: Int, register: Int, name: String, value: Int }
    struct Shot: Sendable { var image: CGImage?, shape = 1.0, writes: [Write], total: Int }
    private var writes: [Write] = [], selected: Int?, strength = 1.0
    private let picture = DotView(), table = Table(), total = Label("", style: "caption", "dim-label").xalign(0).wrap()
    private(set) var widget: Widget!

    init() {
        picture.area.expand()
        picture.over = { [unowned self] c, x, y in
            let across = Double(picture.image?.width ?? 0), down = picture.image?.height ?? 0
            for (i, w) in writes.enumerated() where (0..<down).contains(w.y) {
                // (Those at the sides are between the lines.)
                c.paint(WriteKind(w.register).paint, strength)
                c.circle(min(max(Double(w.x), 0), across) * x, (Double(w.y) + 0.5) * y, radius: i == selected ? 6 : 2.5)
                c.fill()
            }
        }
        let key = WrapBox(spacing: 12)
        for k in WriteKind.allCases {
            key.append(Box(.horizontal, spacing: 5) { DrawingArea(width: 9, height: 9) { c, _, _ in c.color(0, 0, 0, 0.4); c.circle(4.5, 4.5, radius: 4.5); c.fill(); c.paint(k.paint); c.circle(4.5, 4.5, radius: 3.7); c.fill() }.align(vertical: GTK_ALIGN_CENTER); Label(k.rawValue, style: "caption") })
        }
        let dots = Scale(value: 1, range: 0...1, step: 0.05) { [unowned self] in strength = $0; picture.area.queueDraw() }.drawValue(false).size(width: 130).tooltip("Dots")
        table.column("Line, dot", width: 90) { [unowned self] in "\(writes[$0].line), \(writes[$0].dot)" }
        table.column("Register", expand: true) { [unowned self] in writes[$0].name }
        table.column("Value", width: 60, monospace: true) { [unowned self] in String(format: "$%02X", writes[$0].value) }
        table.onSelectionChanged { [unowned self] in selected = $0.first; picture.area.queueDraw() }
        let left = Box(.vertical) { picture.area.style("screen"); Box(.horizontal, spacing: 12) { key.expand(horizontal: true); dots }.margin(10) }
        let right = Box(.vertical) { Box(.vertical, spacing: 10) { ChipsWindow.layers(); total }.margin(12); ScrolledWindow(table).expand() }.size(width: 310)
        widget = Paned(.horizontal, start: left, end: right, position: 700).resizes(start: true, end: false).keep(self)
        poll(widget, { 200 }, { { s in
            let l = s.object("picture_log", ["max": 3000]), p = s.picture()
            let w = (l["changes"] as? [JSON] ?? []).map { w in Write(line: w["line"] as? Int ?? 0, dot: w["dot"] as? Int ?? 0, x: w["x"] as? Int ?? 0, y: w["y"] as? Int ?? 0, register: w["register"] as? Int ?? 0, name: w["name"] as? String ?? "", value: w["value"] as? Int ?? 0) }
            return Shot(image: p.image, shape: 4.0 / 3 * Double(p.height) / Double(max(1, p.width)), writes: w, total: l["total"] as? Int ?? w.count)
        } }) { [unowned self] (s: Shot) in
            total.text = "\(s.total) writes to the video chip last frame"
            if s.writes != writes { writes = s.writes; table.reload(count: writes.count) }
            picture.shape = s.shape
            picture.show(s.image)
        }
        widget.onUnmap { Machine.shared.host?.send { _ = try? $0.command("options", ["logPicture": false]) } }
    }
}
