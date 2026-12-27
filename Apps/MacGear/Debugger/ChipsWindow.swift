import GearKit
import SwiftUI

/// Everything inside: the picture and what changes on its way down, the
/// sound, and what the cartridge has where.
struct ChipsWindow: View {
    enum Tab: String, CaseIterable, Identifiable { case raster = "Raster", sound = "Sound", cartridge = "Cartridge", everything = "The Rest"; var id: Self { self } }
    @State private var machine = Machine.shared
    @State private var tab: Tab
    init(tab: Tab = .raster) { _tab = State(initialValue: tab) }
    private var d: DebuggerModel { machine.debugger }

    var body: some View {
        let _ = d.hardwareNumber
        Group {
            switch tab {
            case .raster: RasterView(h: d.hardware)
            case .sound: SoundView(h: d.hardware)
            case .cartridge: MapperView(h: d.hardware)
            case .everything:
                ScrollView { HStack(alignment: .top, spacing: 40) { PictureRows(h: d.hardware); VStack(alignment: .leading, spacing: 16) { ChipColumns(h: d.hardware); InterruptRows(h: d.hardware) } }.padding(20) }
            }
        }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .navigationTitle("Hardware")
        .navigationSubtitle(machine.isOn ? machine.paused ? "Paused" : "Running" : "The console’s off")
        .toolbar { ToolbarItem(placement: .principal) { Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) } }
        .onAppear { d.watchers += 1; d.wantsHardware += 1; d.refresh() }
        .onDisappear { d.watchers -= 1; d.wantsHardware -= 1 }
        .disabled(!machine.isOn)
    }
}

/// Asks for something again and again, while it's looked at.
struct Polling<T: Sendable>: ViewModifier {
    let every: Duration
    let ask: @Sendable (Gear) throws -> T
    let take: (T) -> Void
    func body(content: Content) -> some View {
        content.task(id: Machine.shared.consoles) {
            while !Task.isCancelled {
                if let v = try? await Machine.shared.host?.answer(ask), !Task.isCancelled { take(v) }
                try? await Task.sleep(for: every)
            }
        }
    }
}
extension View {
    func polling<T: Sendable>(_ every: Duration, _ ask: @escaping @Sendable (Gear) throws -> T, _ take: @escaping (T) -> Void) -> some View { modifier(Polling(every: every, ask: ask, take: take)) }
}

private func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
private func names(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
private func yes(_ v: Any?) -> Bool { v as? Bool ?? false }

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
    var colour: Color { switch self { case .colour: .yellow; case .scroll: .cyan; case .mode: .green; case .memory: .orange; case .other: .white } }
}

/// The last frame, with a dot wherever a register was written.
private struct RasterView: View {
    let h: JSON
    struct Write: Identifiable, Sendable { var id: Int, line: Int, dot: Int, x: Int, y: Int, register: Int, name: String, value: Int }
    struct Shot: Sendable { var image: CGImage?, width: Int, lines: Int, writes: [Write], total: Int }
    @State private var shot: Shot?
    @State private var dots = 1.0
    @State private var selection: Int?
    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        if let s = shot, let i = s.image {
                            Image(decorative: i, scale: 1).resizable().interpolation(.none)
                            Canvas { c, size in
                                let (x, y) = (size.width / Double(max(1, s.width)), size.height / Double(s.lines))
                                for w in s.writes where (0..<s.lines).contains(w.y) {
                                    // (Those at the sides are between the lines.)
                                    let r = w.id == selection ? 6.0 : 2.5, px = min(max(0, Double(w.x) * x), size.width) - r
                                    c.fill(Path(ellipseIn: CGRect(x: px, y: (Double(w.y) + 0.5) * y - r, width: r * 2, height: r * 2)), with: .color(WriteKind(w.register).colour))
                                }
                            }.opacity(dots)
                        }
                    }.frame(width: g.size.width, height: g.size.height)
                }.aspectRatio(4 / 3, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
                HStack {
                    ForEach(WriteKind.allCases, id: \.self) { k in Label { Text(k.rawValue) } icon: { Circle().fill(k.colour).frame(width: 9, height: 9) }.font(.caption) }
                    Spacer()
                    Slider(value: $dots, in: 0...1) { Text("Dots") }.frame(width: 150)
                }.padding(10)
            }.frame(minWidth: 460, maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    LayerSwitches()
                    Text("\(shot?.total ?? 0) writes to the video chip last frame").font(.caption).foregroundStyle(.secondary)
                }.padding(12)
                Table(shot?.writes ?? [], selection: $selection) {
                    TableColumn("Line, dot") { w in Text("\(w.line), \(w.dot)").monospacedDigit() }.width(70)
                    TableColumn("Register") { w in Text(w.name) }.width(130)
                    TableColumn("Value") { w in Text(String(format: "$%02X", w.value)).monospaced() }.width(48)
                }
            }.frame(minWidth: 280, idealWidth: 310, maxWidth: 380)
        }
        .polling(.milliseconds(200), { s in
            let l = s.object("picture_log", ["max": 3000]), p = s.picture()
            let w = (l["changes"] as? [JSON] ?? []).enumerated().map { i, w in
                Write(id: i, line: w["line"] as? Int ?? 0, dot: w["dot"] as? Int ?? 0, x: w["x"] as? Int ?? 0, y: w["y"] as? Int ?? 0, register: w["register"] as? Int ?? 0, name: w["name"] as? String ?? "", value: w["value"] as? Int ?? 0)
            }
            return Shot(image: p.image, width: p.width, lines: p.height, writes: w, total: l["total"] as? Int ?? w.count)
        }, { shot = $0 })
        .onDisappear { Machine.shared.host?.send { _ = try? $0.command("options", ["logPicture": false]) } }
    }
}

/// The background and the sprites, to take away and put back.
struct LayerSwitches: View {
    @State private var machine = Machine.shared
    var body: some View {
        ChipGroup("Layers") {
            HStack(spacing: 5) {
                ForEach(Array(["Background", "Sprites"].enumerated()), id: \.offset) { i, n in
                    let off = machine.hiddenLayers >> i & 1 == 1
                    Button { machine.hide(layers: machine.hiddenLayers ^ 1 << i) } label: { Text(n).font(.caption.bold()).strikethrough(off).foregroundStyle(off ? .red : .primary).padding(.horizontal, 6).padding(.vertical, 4).background(.quaternary, in: RoundedRectangle(cornerRadius: 5)) }
                        .buttonStyle(.plain).help(off ? "Draw \(n) again" : "Don’t draw \(n)")
                }
            }
        }
    }
}

struct PictureRows: View {
    let h: JSON
    var body: some View {
        let p = part(h, "picture")
        ChipGroup("The Picture") {
            ChipRow("Size", "\(p["width"] ?? 0) × \(p["height"] ?? 0)")
            ChipRow("Line, dot", "\(p["line"] ?? 0) of \(p["lines"] ?? 0), \(p["dot"] ?? 0)")
            ChipRow("Frame", "\(p["frame"] ?? 0)")
            ChipRow("Pictures a second", (p["refresh"] as? Double ?? 0).formatted(.number.precision(.fractionLength(2))))
        }
        VideoChip(c: part(h, "chip"))
    }
}

private struct VideoChip: View {
    let c: JSON
    var body: some View {
        let s = part(c, "status"), o = part(c, "port"), n = part(c, "counters"), sega = yes(c["mode4"])
        let at = { (k: String) in String(format: "$%04X", c[k] as? Int ?? 0) }
        ChipGroup(c["name"] as? String ?? "The Video Chip") {
            ChipRow("Mode", c["mode"] as? String ?? "")
            ChipRow("Showing", yes(c["on"]) ? "yes" : "nothing")
            ChipRow("Names, sprites from", "\(at("names")), \(at("sprites"))")
            ChipRow("Their patterns from", "\(at("patterns")), \(at("spritePatterns"))")
            ChipRow("Sprites are", (c["spriteSize"] as? [Int] ?? [8, 8]).map(String.init).joined(separator: " × ") + (yes(c["spritesDoubled"]) ? ", doubled" : ""))
            if sega {
                ChipRow("Scrolled", (c["scroll"] as? [Int] ?? []).map(String.init).joined(separator: ", "))
                ChipRow("Held still, or hidden", names([("topStays", "top rows"), ("rightStays", "right columns"), ("leftHidden", "left column")].filter { yes(c[$0.0]) }.map(\.1)))
            }
            ChipRow("Counters", "V \(n["v"] ?? 0), H \(n["h"] ?? 0), lines to go \(n["line"] ?? 0)")
            ChipRow("It’s seen", names([("vblank", "the end of the picture"), ("overflow", "too many sprites"), ("collision", "a collision")].filter { yes(s[$0.0]) }.map(\.1)))
            ChipRow("The port’s for", String(format: "%@, at $%04X", o["for"] as? String ?? "", o["address"] as? Int ?? 0))
        }
    }
}

/// Every register, as it was last written.
private struct ChipColumns: View {
    let h: JSON
    var body: some View {
        ChipGroup("Its Registers") {
            ForEach(Array((part(h, "chip")["registers"] as? [JSON] ?? []).enumerated()), id: \.offset) { n, r in ChipRow("\(n)  \(r["name"] as? String ?? "")", String(format: "$%02X", r["value"] as? Int ?? 0)) }
        }
    }
}

struct InterruptRows: View {
    let h: JSON
    var body: some View {
        let i = part(h, "interrupts")
        ChipGroup("Interrupts") {
            ChipRow("The processor", "\(yes(i["on"]) ? "listening" : "not listening"), mode \(i["mode"] ?? 0)")
            ForEach(Array((i["list"] as? [JSON] ?? []).enumerated()), id: \.offset) { _, i in
                ChipRow(i["what"] as? String ?? "", "\(yes(i["enabled"]) ? "on" : "off")\(yes(i["asking"]) ? ", waiting" : "")")
            }
        }
        ChipGroup("Controllers") {
            ForEach(Array((h["pads"] as? [JSON] ?? []).enumerated()), id: \.offset) { n, p in
                let kind = p["kind"] as? String ?? "", x = p["x"] as? Int ?? 0
                ChipRow("Player \(n + 1), \(["pad": "a pad", "phaser": "a Light Phaser", "paddle": "a paddle"][kind] ?? "nothing")", kind == "phaser" ? x < 0 ? "off the screen" : "at \(x), \(p["y"] ?? 0)" : kind == "paddle" ? "at \(x)" : names(p["buttons"]))
            }
        }
    }
}

/// The four plain voices and the FM chip's, to look at and to silence.
struct VoicesView: View {
    let h: JSON
    var compact = false
    var body: some View {
        let l = part(h, "sound")["voices"] as? [JSON] ?? []
        Text(compact ? "Click a voice to silence it." : "Three square waves and some noise; and, if there’s the FM sound, nine of its voices, or six and five drums. Click one to silence it.").font(.caption).foregroundStyle(.secondary)
        HStack(spacing: compact ? 3 : 10) {
            ForEach(Array(l.enumerated()), id: \.offset) { _, v in
                let muted = yes(v["muted"]), name = v["name"] as? String ?? "", n = v["voice"] as? Int ?? 0
                let level = Double(v["level"] as? Int ?? 0) / 1023 * (yes(v["heard"]) ? 1 : 0.15)
                Button { Machine.shared.mute(voices: l.reduce(0) { $0 | (yes($1["muted"]) ? 1 << ($1["voice"] as? Int ?? 0) : 0) } ^ 1 << n) } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                            RoundedRectangle(cornerRadius: 4).fill(muted ? Color.gray : n < 3 ? Theme.blue : n == 3 || n > 12 ? Theme.red : Theme.green).frame(height: (compact ? 40 : 120) * min(1, max(0, level)))
                        }.frame(height: compact ? 40 : 120)
                        Text(compact ? String(name.last.map { $0.isNumber ? $0 : name.first! } ?? " ") : name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6).strikethrough(muted).foregroundStyle(muted ? .red : .primary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(name).accessibilityLabel("\(name)\(muted ? ", silenced" : "")")
            }
        }
    }
}

private struct SoundView: View {
    let h: JSON
    var body: some View {
        let s = part(h, "sound"), all = s["voices"] as? [JSON] ?? [], stereo = s["stereo"] as? Int ?? 0xFF
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VoicesView(h: h)
                HStack(alignment: .top, spacing: 40) {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                        GridRow { ForEach(["Voice", "Now", "Playing", "Pitch", "Left, right"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                        Divider()
                        ForEach(Array(all.enumerated()), id: \.offset) { _, v in
                            let kind = v["kind"] as? String ?? "", on = v["phase"] as? String == "on", side = v["volume"] as? [Int] ?? [0, 0], hz = v["hz"] as? Double ?? 0
                            GridRow {
                                Text(v["name"] as? String ?? "")
                                Text(on ? yes(v["heard"]) ? "on" : "on, but not heard" : "off")
                                Text(["square": "a square wave", "noise": "noise", "buzz": "a buzz", "drum": "a drum"][kind] ?? kind)
                                Text(hz > 0 && on ? "\(Int(hz)) Hz" : "").monospacedDigit()
                                Text("\(side[0]), \(side[1])").monospacedDigit()
                            }.font(.callout)
                        }
                    }
                    ChipGroup("All Together") {
                        ChipRow("The plain voices", yes(s["psg"]) ? "heard" : "not heard")
                        ChipRow("The FM sound", !yes(s["fmFitted"]) ? "not there" : yes(s["fm"]) ? yes(s["drums"]) ? "heard, with drums" : "heard" : "not heard")
                        ChipRow("Left and right", String(format: "$%02X", stereo))
                    }.frame(maxWidth: 260)
                }
            }.padding(20)
        }
    }
}

/// Which part of the ROM's where, and what the cartridge was last told.
private struct MapperView: View {
    let h: JSON
    var body: some View {
        let m = part(h, "mapper"), banks = m["banks"] as? [JSON] ?? [], control = m["control"] as? Int ?? 0
        ScrollView {
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("What the Processor Sees").font(.headline)
                    ForEach(Array(banks.enumerated()), id: \.offset) { _, b in
                        let from = b["from"] as? Int ?? 0, size = b["size"] as? Int ?? 0x4000, what = b["what"] as? String ?? "", hue = what == "Cartridge" ? Theme.blue : what.contains("emory") ? Theme.green : Theme.red
                        HStack {
                            Text(String(format: "$%04X–%04X", from, from + size - 1)).monospaced().foregroundStyle(.secondary)
                            Spacer()
                            Text(what)
                            Text(b["text"] as? String ?? "").monospaced().bold()
                        }
                        .padding(.horizontal, 14).frame(height: Double(size) / 0x4000 * 66)
                        .background(hue.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(hue.opacity(0.6)) }
                    }
                }.frame(width: 380)
                ChipGroup("The Cartridge") {
                    ChipRow("Mapper", m["name"] as? String ?? "")
                    ChipRow("Its registers", (m["registers"] as? [Int] ?? []).map { String(format: "%02X", $0) }.joined(separator: " "))
                    ChipRow("Port $3E", String(format: "$%02X", control))
                }.frame(maxWidth: 300)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }
}
