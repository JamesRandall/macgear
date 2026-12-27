import GearKit
import SwiftUI

/// Video memory as it is now: the map whole, the tiles that it and the
/// sprites are made of, the sprites, and the colours.
struct VideoView: View {
    enum Tab: String, CaseIterable, Identifiable { case maps = "Map", tiles = "Tiles", sprites = "Sprites", colours = "Colours"; var id: Self { self } }
    struct Drawn: Sendable { var image: CGImage?, width = 0, height = 0 }
    struct Sprite: Identifiable, Sendable { var id: Int, x: Int, y: Int, width: Int, height: Int, address: Int, palette: Int, front: Bool, visible: Bool }
    struct Info: Sendable { var width = 256, height = 192, left = 0, top = 0, names = 0x3800, sega = true, gear = false, ready = false, sprites: [Sprite] = [], colours: [Int] = [], raw: [Int] = [] }
    @State private var machine = Machine.shared
    @State private var tab: Tab
    @State private var drawn = Drawn()
    @State private var info = Info()
    @State private var address = 0
    @State private var palette = 0
    @State private var zoom = 2.0
    @State private var frame = true
    @State private var selected: Int?
    @State private var chosen = 0
    @State private var at: CGPoint?
    /// The console it last showed.
    @MainActor private(set) static weak var answered: EmulatorHost?
    init(tab: Tab = .maps) { _tab = State(initialValue: tab) }

    private var what: (String, [String: any Sendable]) {
        switch tab {
        case .maps: ("map", [:])
        case .tiles: ("tiles", ["address": address, "palette": info.sega ? palette & 1 : palette == 0 ? 15 : palette, "columns": 32, "rows": info.sega ? 16 : 32])
        case .sprites: ("sprites", [:])
        case .colours: ("palette", [:])
        }
    }

    var body: some View {
        HSplitView {
            Group { if tab == .colours { colours } else { picture } }
                .frame(minWidth: 460, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity).background(Color(white: 0.12))
            side.frame(minWidth: 290, idealWidth: 310, maxWidth: 380)
        }
        .navigationTitle("Video Memory")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) { Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
            ToolbarItem { Picker("Zoom", selection: $zoom) { ForEach([0.5, 1, 2, 3, 4], id: \.self) { Text("\($0.formatted())×").tag($0) } } }
            ToolbarItem { Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }.help("Copy the picture") }
        }
        .onChange(of: machine.consoles) { (drawn, info, selected, address, palette) = (Drawn(), Info(), nil, 0, 0) }
        .task(id: "\(machine.consoles) \(tab) \(info.sega) \(address) \(palette)") {
            while !Task.isCancelled {
                let (w, a) = what
                let h = machine.host
                if let r = try? await h?.answer({ s in (Self.draw(s, w, a), Self.look(s)) }) {
                    if Task.isCancelled { return }
                    Self.answered = h
                    (drawn, info) = r
                }
                try? await Task.sleep(for: .milliseconds(machine.paused ? 300 : 100))
            }
        }
        .overlay { if !machine.isOn { ContentUnavailableView("The console’s off", systemImage: "power") } }
    }

    nonisolated private static func draw(_ s: Gear, _ what: String, _ a: [String: any Sendable]) -> Drawn {
        guard let p = s.picture(of: what, a) else { return Drawn() }
        return Drawn(image: CGImage.pixels(p.pixels, width: p.width, height: p.height, alpha: true), width: p.width, height: p.height)
    }
    nonisolated private static func look(_ s: Gear) -> Info {
        let h = s.object("hardware"), c = h["chip"] as? JSON ?? [:], p = h["picture"] as? JSON ?? [:]
        let scroll = c["scroll"] as? [Int] ?? [0, 0], sega = c["mode4"] as? Bool ?? true, gear = p["window"] as? Bool ?? false
        var i = Info(width: p["width"] as? Int ?? 256, height: p["height"] as? Int ?? 192, names: c["names"] as? Int ?? 0, sega: sega, gear: gear, ready: true)
        // (It's moved right by its scroll, so what's at the left is that much further left. And a Game Gear only shows the middle.)
        if sega { (i.left, i.top) = (256 - scroll[0] + (gear ? 48 : 0), scroll[1] + (gear ? 24 : 0)) }
        i.sprites = s.list("sprites").map { d in
            let n = { (k: String) in d[k] as? Int ?? 0 }
            return Sprite(id: n("number"), x: n("x"), y: n("y"), width: n("width"), height: n("height"), address: n("address"), palette: n("palette"), front: d["front"] as? Bool ?? false, visible: d["visible"] as? Bool ?? false)
        }
        i.colours = (s.picture(of: "palette")?.pixels ?? []).map { Int($0 & 0xFF) << 16 | Int($0 & 0xFF00) | Int($0 >> 16 & 0xFF) }
        let hex = Array((s.object("peek", ["space": "palette", "address": 0, "length": gear ? 64 : 32])["hex"] as? String ?? "").filter(\.isHexDigit))
        let bytes = stride(from: 0, to: hex.count - 1, by: 2).map { Int(String(hex[$0..<$0 + 2]), radix: 16) ?? 0 }
        i.raw = gear ? stride(from: 0, to: bytes.count - 1, by: 2).map { bytes[$0] | bytes[$0 + 1] << 8 } : bytes
        return i
    }

    private var subtitle: String {
        guard machine.isOn else { return "" }
        guard let p = at, tab != .colours else { return !info.ready ? "" : "\(info.width) × \(info.height)" }
        let (x, y) = (Int(p.x), Int(p.y))
        switch tab {
        case .tiles:
            let size = info.sega ? 32 : 8, at = address + (y / 8 * 32 + x / 8) * size
            return String(format: "Tile $%03X, at $%04X", at / size, at & 0x3FFF)
        case .maps: return "Character \(x / 8), \(y / 8), named at " + String(format: "$%04X", info.names + (y / 8 * 32 + x / 8) * (info.sega ? 2 : 1))
        case .sprites: return "Sprite \(y / 16 * 16 + x / 16)"
        default: return "\(x), \(y)"
        }
    }

    private var picture: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                if let i = drawn.image { Image(decorative: i, scale: 1).resizable().interpolation(.none).frame(width: Double(drawn.width) * zoom, height: Double(drawn.height) * zoom) }
                if tab == .maps, frame { screen }
                if tab == .sprites, let n = selected {
                    let (w, h) = (Double(drawn.width) / 16 * zoom, Double(drawn.height) / (info.sega ? 4 : 2) * zoom)
                    Rectangle().strokeBorder(.tint, lineWidth: 2).frame(width: w, height: h).offset(x: Double(n % 16) * w, y: Double(n / 16) * h)
                }
            }
            .background(Color(white: 0.2))
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let p) = $0 { at = CGPoint(x: p.x / zoom, y: p.y / zoom) } else { at = nil } }
            .onTapGesture { p in
                if tab == .sprites, drawn.width > 0 { selected = min(info.sega ? 63 : 31, Int(p.y / zoom) / 16 * 16 + Int(p.x / zoom) / 16) }
            }
            .clipped()
            .padding(16)
        }.defaultScrollAnchor(.topLeading)
    }

    /// What of the map's on the screen: it goes round.
    private var screen: some View {
        let w = max(1, drawn.width), h = max(1, drawn.height), x = info.left % w, y = info.top % h
        return ForEach(0..<4) { i in
            Rectangle().strokeBorder(.yellow, lineWidth: 1.5).frame(width: Double(info.width) * zoom, height: Double(info.height) * zoom).offset(x: Double(x - i % 2 * w) * zoom, y: Double(y - i / 2 * h) * zoom)
        }.allowsHitTesting(false)
    }

    private var colours: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 16), spacing: 6) {
            ForEach(Array(info.colours.enumerated()), id: \.offset) { n, c in
                RoundedRectangle(cornerRadius: 3).fill(colour(c)).aspectRatio(1, contentMode: .fit)
                    .overlay { if n == chosen { RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: 2.5) } }
                    .onTapGesture { chosen = n }.accessibilityLabel("Colour \(n)")
            }
        }.padding(20)
    }

    @ViewBuilder private var side: some View {
        switch tab {
        case .maps:
            Form {
                Section {
                    LabeledContent("Characters", value: "\(drawn.width / 8) × \(drawn.height / 8)")
                    LabeledContent("Named from", value: String(format: "$%04X", info.names))
                    LabeledContent("On the screen", value: "\(info.width) × \(info.height)")
                    Toggle("Show what’s on the screen", isOn: $frame)
                }
                Section { LayerSwitches() } footer: { Text("The yellow frame’s where it’s scrolled to now. A program can move it on the way down, and many do.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        case .tiles:
            let size = info.sega ? 32 : 8, row = 32 * size
            Form {
                Section {
                    LabeledContent("From", value: String(format: "$%04X", address))
                    if info.sega { Stepper("Half of it", value: $address, in: 0...0x2000, step: 0x2000) } else { Stepper("A third", value: $address, in: 0...0x3800, step: 0x800) }
                    Stepper("A row", value: $address, in: 0...0x4000 - row, step: row)
                    if info.sega { Picker("Palette", selection: $palette) { Text("The background’s").tag(0); Text("The sprites’").tag(1) } }
                }
                Section { Text(info.sega ? "What the background and the sprites are made of, 8 dots by 8, in up to sixteen colours. The background can use either palette, and sprites only their own." : "What the background and the sprites are made of, 8 dots by 8. There’s only on and off here: the colours are kept somewhere else.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        case .sprites:
            Table(info.sprites, selection: $selected) {
                TableColumn("") { s in Text("\(s.id)").foregroundStyle(s.visible ? .primary : .tertiary) }.width(26)
                TableColumn("Where") { s in Text("\(s.x), \(s.y)").foregroundStyle(s.visible ? .primary : .tertiary) }.width(80)
                TableColumn("Size") { s in Text("\(s.width)×\(s.height)") }.width(42)
                TableColumn("At") { s in Text(String(format: "$%04X", s.address)).monospaced() }.width(48)
                TableColumn("") { s in Text(info.sega ? "" : "colour \(s.palette)") }.width(60)
            }.monospacedDigit()
        case .colours:
            Form {
                Section("Colour \(chosen)") {
                    let c = info.colours.indices.contains(chosen) ? info.colours[chosen] : 0, k = info.raw.indices.contains(chosen) ? info.raw[chosen] : 0
                    RoundedRectangle(cornerRadius: 8).fill(colour(c)).frame(height: 70)
                    LabeledContent("Red, green, blue", value: info.gear ? "\(k & 15), \(k >> 4 & 15), \(k >> 8 & 15)" : info.sega ? "\(k & 3), \(k >> 2 & 3), \(k >> 4 & 3)" : "fixed")
                    if info.sega {
                        LabeledContent("As it’s kept", value: String(format: info.gear ? "$%03X" : "$%02X", k))
                        ColorPicker("Change it", selection: Binding(get: { colour(c) }, set: { change($0) }), supportsOpacity: false)
                    }
                }
                Section { Text(!info.sega ? "The TMS9918’s fifteen colours, and clear. They’re always these." : "\(chosen < 16 ? "The background’s" : "The sprites’") palette, colour \(chosen % 16)." + (chosen == 16 ? " Sprites are clear where they’re this colour, but the background isn’t." : "")).foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        }
    }

    private func change(_ c: Color) {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
        let (most, bits) = info.gear ? (15.0, 4) : (3.0, 2)
        let v = [n.redComponent, n.greenComponent, n.blueComponent].enumerated().reduce(0) { $0 | Int(($1.element * most).rounded()) << ($1.offset * bits) }
        machine.debugger.run("poke", ["space": "palette", "address": info.gear ? chosen * 2 : chosen, "value": v, "size": info.gear ? 2 : 1])
    }
    private func copy() {
        guard let i = drawn.image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
    }
}

func colour(_ rgb: Int) -> Color { Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255) }
