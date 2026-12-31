import GearKit
import CGtk
import Foundation

/// The first thing MacGear shows (unless Preferences says otherwise): its
/// three parts, the console, the Game Library and the debugger, and things
/// worth trying.
@MainActor
enum WelcomeWindow {
    private static var m: Machine { .shared }
    private static func go(_ run: () -> Void) { run(); Windows.dismiss(.welcome) }
    private static func play(_ n: Int) { if let u = Included.all[n].url { m.open(u) } }

    static func make() -> Window {
        let hero = Box(.horizontal, spacing: 32) {
            Box(.vertical, spacing: 12) {
                Label("Welcome to", style: "title-2", "dim-label").xalign(0)
                name().style("hero").xalign(0)
                Label("The Game Gear and the Master System on your computer. Put a cartridge in and play, look through your library, or take the whole machine apart while it runs.", style: "title-4", "dim-label").xalign(0).wrap().maxWidthChars(48)
                ButtonsArt.make(20).align(horizontal: GTK_ALIGN_START)
            }.expand(horizontal: true).align(vertical: GTK_ALIGN_CENTER)
            Seaplane.make().align(vertical: GTK_ALIGN_CENTER)
        }
        let cards = Box(.horizontal, spacing: 18) {
            card("first", "The Console", "A handheld or a console, whichever the cartridge is for, with the FM sound chip if you like. Play with controllers or the keyboard, or aim a Light Phaser with the mouse. Rewind when it goes wrong.", Art.cartridge()) {
                if let g = GameLibrary.shared.recent.first { Button("Continue \(g.title)") { go { m.open(g.url, resume: m.hasResume(g.url)) } }.tooltip("Pick up where you left off") }
                Button("Try a Demo") { go { play(0) } }.tooltip("One of the programs that come with \(App.name)")
                Button("Open a Game…") { m.openGame() }.style("first").tooltip("A cartridge: GG, SMS, SG or BIN, zipped or not. Or Z80 source")
            }
            card("second", "Game Library", "Drag in your games, or a whole folder of them, and they’re sorted, named and ready. With the 8‑Bit Classics, a Top 25 to look out on your shelves.", Art.covers()) {
                Button("Browse Games") { go { Windows.open(.library) } }.style("second")
            }
            card("third", "The Debugger", "Step forwards, or backwards. Watch memory, look inside video memory, silence a voice, hide the sprites, patch code as it runs, and see which routine is eating the frame.", Art.code()) {
                Button("Look at Video Memory") { go { Windows.open(.console); Windows.open(.video) } }
                Button("Open the Debugger") { go { Windows.open(.console); Windows.open(.debugger) } }.style("third")
            }
        }.homogeneous()
        let explore = Box(.horizontal, spacing: 12) {
            tile("network-server-symbolic", "red", "Let an AI drive", "Connect an agent with MCP") { Windows.open(.agentSetup) }
            tile("emoji-travel-symbolic", "green", "Watch a train go by", "One background, many speeds") { go { play(1) } }
            tile("find-location-symbolic", "blue", "Shoot some clays", "The mouse is a Light Phaser") { go { play(2) } }
            tile("starred-symbolic", "red", "What’s new in \(WhatsNew.version)", "Everything in this version", new: WhatsNew.unseen) { Windows.open(.whatsNew) }
        }.homogeneous()
        let all = LaunchScreen.allCases
        let launch = DropDown(all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
        let footer = Box(.horizontal, spacing: 10) {
            Label("When \(App.name) opens, show", style: "dim-label")
            launch
            Spacer()
            Label("Menu ▸ Welcome to \(App.name) brings this back.", style: "dim-label")
        }
        let body = Box(.vertical, spacing: 24) { hero; cards; Label("Things to Try", style: "heading", "dim-label").xalign(0); explore; footer }.margin(top: 0, bottom: 22, start: 36, end: 36)
        let w = toolWindow("Welcome to \(App.name)", 1080, 960, header: HeaderBar(title: Label("")), ScrolledWindow(body, horizontal: GTK_POLICY_NEVER).expand())
        w.style("home")
        // (It's dark whatever the rest of the desktop is.)
        w.minimumSize(width: 900, height: 480)
        body.onDropFiles { u, _, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            go { m.open(f) }
            return true
        }
        // A cartridge chosen from here has gone in.
        let before = m.consoles
        w.track { if m.consoles != before { MainLoop.after(0) { w.close() } } }
        return w
    }

    /// Its name, from red to green to blue.
    private static func name() -> Label {
        let last = Double(App.name.count - 1)
        return Label(markup: App.name.enumerated().map { n, c in
            let at = Double(n) / last * 2, (a, b, f) = at < 1 ? (Look.red, Look.green, at) : (Look.green, Look.blue, at - 1)
            let v = [(a.r, b.r), (a.g, b.g), (a.b, b.b)].map { Int(($0.0 + ($0.1 - $0.0) * f) * 255) }
            return String(format: "<span color=\"#%02X%02X%02X\">", v[0], v[1], v[2]) + "\(c)</span>"
        }.joined())
    }
    private static func card(_ style: String, _ title: String, _ blurb: String, _ art: Widget, @WidgetList _ actions: () -> [Widget]) -> Widget {
        Box(.vertical, spacing: 12) {
            art.size(height: 132)
            Label(title, style: "title-2").xalign(0)
            Label(blurb, style: "dim-label").xalign(0).wrap().align(vertical: GTK_ALIGN_START).expand(vertical: true)
            Box(.vertical, spacing: 8, actions)
        }.style("home-card", style)
    }
    private static func tile(_ icon: String, _ colour: String, _ title: String, _ detail: String, new: Bool = false, _ run: @escaping () -> Void) -> Widget {
        Button(child: Box(.horizontal, spacing: 12) {
            Icon(icon, size: 22).style(colour)
            Box(.vertical, spacing: 2) { Label(title, style: "heading").xalign(0).ellipsize(); Label(detail, style: "caption", "dim-label").xalign(0).ellipsize() }.expand(horizontal: true)
            if new { Label("New", style: "new").align(vertical: GTK_ALIGN_CENTER) }
        }, run).style("explore")
    }
}

/// Something that moves, drawn so many times a second while it can be seen.
@MainActor
func moving(_ width: Int32, _ height: Int32, _ perSecond: Double, _ draw: @escaping @MainActor (Cairo, Double, Double, Double) -> Void) -> DrawingArea {
    let from = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600), started = CACurrentMediaTime()
    let d = DrawingArea(width: width, height: height) { c, w, h in draw(c, w, h, from + CACurrentMediaTime() - started) }
    var last = 0.0
    d.onTick { _ in
        let t = CACurrentMediaTime()
        if t - last >= 1 / perSecond - 0.004 { last = t; d.queueDraw() }
        return true
    }
    return d.canTarget(false)
}

private let red = Look.red, green = Look.green, blue = Look.blue
private func grey(_ v: Double) -> Paint { Paint(v, v, v) }

private extension Cairo {
    /// Fills it with a colour that's lit from somewhere.
    func shine(_ x: Double, _ y: Double, _ far: Double, _ a: Paint, _ b: Paint) {
        let p = cairo_pattern_create_radial(x, y, 0, x, y, far)
        cairo_pattern_add_color_stop_rgb(p, 0, a.r, a.g, a.b)
        cairo_pattern_add_color_stop_rgb(p, 1, b.r, b.g, b.b)
        cairo_set_source(context, p)
        cairo_fill(context)
        cairo_pattern_destroy(p)
    }
    func disc(_ x: Double, _ y: Double, _ r: Double, _ p: Paint) { paint(p); circle(x, y, radius: r); fill() }
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ p: Paint) { paint(p); roundedRectangle(x, y, w, h, radius: r); fill() }
}

/// The buttons there are: Start, and then 1 and 2.
@MainActor
enum ButtonsArt {
    static func make(_ s: Double) -> Widget {
        DrawingArea(width: Int32(s * 5.7), height: Int32(s * 1.9)) { c, _, h in
            let y = h / 2, font = "Sans Bold \(Int(s * 0.38))px", m = c.measure("START", font: font)
            c.roundedRectangle(0, y - s * 0.44, s * 1.7, s * 0.62, radius: s * 0.31)
            c.shade((0, y - s * 0.44), (0, y + s * 0.18), [(grey(0.42), 1), (grey(0.24), 1)])
            c.color(1, 1, 1, 0.6)
            c.text("START", x: (s * 1.7 - m.width) / 2, y: y + s * 0.28, font: font)
            for (i, (l, k)) in [("1", red), ("2", blue)].enumerated() {
                let x = s * (2.925 + 1.95 * Double(i)), r = s * 0.725, font = "Sans Heavy \(Int(s * 0.66))px", m = c.measure(l, font: font)
                c.circle(x, y, radius: r)
                c.shine(x - r * 0.3, y - r * 0.5, s, k, Paint(k.r * 0.6, k.g * 0.6, k.b * 0.6))
                c.color(1, 1, 1, 0.35); c.circle(x, y, radius: r - s * 0.035); c.stroke(width: s * 0.07)
                c.color(1, 1, 1)
                c.text(l, x: x - m.width / 2, y: y - m.height / 2, font: font)
            }
        }.align(horizontal: GTK_ALIGN_CENTER).canTarget(false)
    }
}

/// What it was good at: a great many colours for something in your hands,
/// and a background that's scrolled by a different amount on every line.
@MainActor
enum Seaplane {
    private static let across = 100
    private static func land(_ x: Int, _ a: Double, _ b: Double, _ tall: Double) -> Int { max(0, Int((sin(Double(x) * a) + sin(Double(x) * b + 1.7) * 0.7) * tall)) }

    static func make() -> Widget {
        moving(420, 250, 30) { c, w, h, t in
            c.roundedRectangle(0, 0, w, h, radius: 58)
            c.shade((0, 0), (0, h), [(grey(0.23), 1), (grey(0.09), 1)])
            c.color(1, 1, 1, 0.16); c.roundedRectangle(0.75, 0.75, w - 1.5, h - 1.5, radius: 57); c.stroke(width: 1.5)
            // The pad to the left, and the buttons to the right.
            let y = h / 2
            c.color(0, 0, 0, 0.35); c.circle(39, y, radius: 28); c.fill()
            c.box(31, y - 23, 16, 46, 4, grey(0.34)); c.box(16, y - 8, 46, 16, 4, grey(0.34))
            c.box(w - 53, y - 28, 26, 9, 4.5, green)
            for (dx, dy, k) in [(-13.0, 13.0, red), (13, -7, blue)] {
                c.color(0, 0, 0, 0.4); c.circle(w - 40 + dx, y + 16.5 + dy, radius: 13.5); c.fill()
                c.disc(w - 40 + dx, y + 14.5 + dy, 13.5, k)
            }
            c.box(72, 16, w - 144, h - 32, 14, grey(0))
            c.save()
            c.roundedRectangle(86, 34, w - 172, h - 68, radius: 5)
            c.clip()
            c.translate(86, 34)
            picture(c, w - 172, h - 68, t)
            c.restore()
        }.accessibleLabel("A black handheld, with a seaplane over some islands on its screen")
    }

    private static func picture(_ c: Cairo, _ width: Double, _ height: Double, _ t: Double) {
        let px = width / Double(across), down = Int(height / px) + 1, sea = down * 58 / 100
        func dot(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ p: Paint, _ a: Double = 1) { c.paint(p, a); c.rectangle(Double(x) * px, Double(y) * px, Double(w) * px + 0.5, Double(h) * px + 0.5); c.fill() }
        let white = grey(1), black = grey(0)
        // Late afternoon: from deep blue down to pink, three lines to a colour.
        for y in stride(from: 0, to: sea, by: 3) {
            let f = Double(y) / Double(sea)
            dot(0, y, across, 3, Paint(0.16 + f * 0.84, 0.34 + f * 0.34, 0.78 - f * 0.12))
        }
        for (i, cloud) in [(10, 7, 16), (62, 13, 20), (112, 4, 13)].enumerated() {
            let x = (cloud.0 + 420 - Int(t * (2 + Double(i))) % 140) % 140 - 24
            for r in 0..<4 { dot(x + (3 - r) * 2 - r % 2, cloud.1 + r, cloud.2 - (3 - r) * 4 + r, 1, white, r == 3 ? 0.55 : 0.9) }
        }
        // Islands, the near ones faster and greener.
        for (speed, a, b, tall, colour, top) in [(4.0, 0.07, 0.17, 8.0, Paint(0.42, 0.36, 0.62), Paint(0.60, 0.48, 0.70)), (9, 0.09, 0.23, 6, Paint(0.10, 0.42, 0.36), Paint(0.30, 0.72, 0.40))] {
            for x in 0..<across {
                let h = land(x + Int(t * speed), a, b, tall)
                if h > 0 { dot(x, sea - h, 1, h, colour); dot(x, sea - h, 1, max(1, h / 4), top) }
            }
        }
        // The sea: each line's its own speed, which is the trick.
        for y in sea..<max(sea + 1, down) {
            let n = y - sea, f = Double(n) / Double(max(1, down - sea)), slide = Int(t * (6 + Double(n) * 2.2))
            dot(0, y, across, 1, Paint(0.08 + (1 - f) * 0.42, 0.36 + (1 - f) * 0.24, 0.62 + (1 - f) * 0.12))
            let every = 17 + (n * 7) % 11, wide = 2 + n / 6
            for k in 0...across / every + 1 { dot(k * every - (slide + n * 13) % every, y, wide, 1, white, n % 3 == 0 ? 0.42 : 0.14) }
        }
        // The plane, and its reflection
        let x = 38 + Int(sin(t * 0.5) * 9), y = sea - 19 + Int(sin(t * 1.1) * 3), light = Look.light
        dot(x + 3, sea + 8, 20, 1, black, 0.25); dot(x + 6, sea + 10, 13, 1, black, 0.18)
        dot(x, y + 2, 25, 4, red); dot(x + 2, y + 6, 20, 1, Paint(0.62, 0.10, 0.16)); dot(x + 1, y + 2, 23, 1, Paint(1, 0.55, 0.5))
        dot(x - 2, y - 2, 4, 5, red); dot(x - 3, y - 2, 3, 2, light)
        dot(x + 13, y, 5, 2, Paint(0.70, 0.92, 1)); dot(x + 12, y, 1, 2, red)
        dot(x + 6, y - 3, 16, 2, light); dot(x + 6, y - 1, 16, 1, grey(0.62)); dot(x + 8, y, 1, 3, grey(0.4)); dot(x + 20, y, 1, 3, grey(0.4))
        dot(x + 8, y + 7, 1, 3, grey(0.4)); dot(x + 18, y + 7, 1, 3, grey(0.4))
        dot(x + 4, y + 10, 20, 2, light); dot(x + 6, y + 12, 16, 1, grey(0.6))
        let turn = Int(t * 24) % 3
        dot(x + 25, y + [0, 2, 1][turn], 1, [8, 4, 6][turn], white, 0.75)
        c.color(0, 0, 0, 0.12)
        for l in stride(from: 0.0, to: height, by: px) { c.rectangle(0, l, width, 0.7) }
        c.fill()
    }
}

@MainActor
private enum Art {
    private static func back(_ c: Cairo, _ w: Double, _ h: Double, _ a: (Paint, Double), _ b: (Paint, Double)) {
        c.roundedRectangle(0, 0, w, h, radius: 12)
        c.clip()
        c.rectangle(0, 0, w, h)
        c.shade((0, 0), (w, h), [a, b])
    }
    /// A cartridge, going into a black handheld.
    static func cartridge() -> Widget {
        moving(200, 132, 30) { c, w, h, t in
            back(c, w, h, (red, 0.55), (blue, 0.30))
            let x = w / 2 - 39, y = h - 124 + 6 * sin(t * 1.3)
            c.color(0, 0, 0, 0.3); c.roundedRectangle(x - 2, y + 2, 82, 64, radius: 8); c.fill()
            c.roundedRectangle(x, y, 78, 62, radius: 6)
            c.shade((x, y), (x, y + 62), [(grey(0.32), 1), (grey(0.18), 1)])
            c.box(x + 6, y + 6, 66, 36, 3, Look.light)
            for (i, up) in [10.0, 18, 13, 24, 16, 8].enumerated() { c.paint([red, green, blue][i % 3]); c.rectangle(x + 11 + Double(i) * 10, y + 36 - up, 6, up); c.fill() }
            // The top half of it, from the front. (Its foot's out of sight.)
            let left = w / 2 - 128, top = h - 74
            c.color(0, 0, 0, 0.25); c.roundedRectangle(left - 2, top - 3, 260, 120, radius: 32); c.fill()
            c.roundedRectangle(left, top, 256, 120, radius: 30)
            c.shade((0, top), (0, h), [(grey(0.24), 1), (grey(0.10), 1)])
            c.box(w / 2 - 59, top + 12, 118, 104, 8, grey(0))
            c.roundedRectangle(w / 2 - 52, top + 19, 104, 90, radius: 4)
            c.shade((0, top + 19), (0, top + 109), [(blue, 1), (green, 0.8)])
            c.box(left + 22 + 10.5, h - 44, 11, 32, 3, grey(0.38)); c.box(left + 22, h - 33.5, 32, 11, 3, grey(0.38))
            c.disc(left + 256 - 50, h - 24, 9, red); c.disc(left + 256 - 27, h - 29, 9, blue)
        }
    }
    /// Some covers, fanned out: the user's own, or the Classics'.
    static func covers() -> Widget {
        let l = GameLibrary.shared, mine = l.games.filter { l.cover($0) != nil }.prefix(5)
        let all: [Cover.What] = mine.count >= 5 ? mine.map { .of($0) } : [7, 10, 1, 2, 16].map { .of(Classic.all[$0]) }
        return DrawingArea(width: 200, height: 132) { c, w, h in
            back(c, w, h, (green, 0.40), (blue, 0.18))
            for i in [0, 4, 1, 3, 2] {
                let place = Double(i) - 2
                c.save()
                c.translate(w / 2 + place * 42, h / 2 + 48 + abs(place) * 7)
                cairo_rotate(c.context, place * 9 * .pi / 180)
                c.translate(-42, -84)
                c.color(0, 0, 0, 0.35); c.roundedRectangle(-2, 0, 88, 88, radius: 7); c.fill()
                c.roundedRectangle(0, 0, 84, 84, radius: 5)
                c.clip()
                Cover.draw(c, all[i], 84, 84)
                c.restore()
            }
        }.canTarget(false)
    }
    /// Code scrolling past a breakpoint.
    private static let lines = ["ld      a, :Shoal", "ld      ($FFFF), a", "ld      hl, Shoal", "ld      b, (hl)", "bit     5, (ix+3)", "call    nz, DrawFish", "in      a, ($DC)", "cpl", "and     $3F", "ld      c, $BE", "otir", "djnz    Swim"]
    private static let places = [2, 3, 3, 1, 4, 3, 2, 1, 2, 2, 2, 2].reduce(into: [0x41A4]) { $0.append($0.last! + $1) }
    static func code() -> Widget {
        moving(200, 132, 4) { c, w, h, t in
            back(c, w, h, (Paint(0.10, 0.17, 0.32), 1), (Paint(0.05, 0.08, 0.16), 1))
            for row in 0..<7 {
                let i = (Int(t / 0.8) + row) % lines.count, y = h / 2 + (Double(row) - 3.5) * 18, font = "Monospace 12px"
                if row == 3 { c.paint(green); c.rectangle(0, y, w, 18); c.fill() }
                if i == 4 { c.disc(16, y + 9, 4, red) }
                if row == 3 { c.color(0, 0, 0, 0.5) } else { c.color(1, 1, 1, 0.35) }
                c.text(String(format: "01:%04X", places[i]), x: 28, y: y + 1, font: font)
                if row == 3 { c.color(0, 0, 0) } else { c.color(1, 1, 1, 0.85) }
                c.text(lines[i], x: 88, y: y + 1, font: font)
            }
        }
    }
}
