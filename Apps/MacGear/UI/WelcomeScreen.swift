import SwiftUI

/// The first thing MacGear shows (unless Settings says otherwise): its
/// three parts, the console, the Game Library and the debugger, and things
/// worth trying. (After MacBeeb's and MacArch's.)
struct WelcomeScreen: View {
    static let title = "Welcome to MacGear"
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    @State private var library = GameLibrary.shared
    @State private var unseen = WhatsNew.unseen

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            hero
            HStack(alignment: .top, spacing: 18) { consoleCard; gamesCard; debugCard }
                .fixedSize(horizontal: false, vertical: true)
            explore
            footer
        }
        .padding(.horizontal, 36).padding(.top, 30).padding(.bottom, 22)
        .frame(width: 1060)
        .background(HomeBackground())
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: Machine.canOpen) else { return false }
            go { Machine.shared.open(u) }
            return true
        }
    }

    private func go(_ action: () -> Void) {
        action()
        Windows.dismiss?(id: Windows.ID.welcome.rawValue)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Welcome to").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                Text("MacGear")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Theme.red, Theme.green, Theme.blue], startPoint: .leading, endPoint: .trailing))
                Text("The Game Gear and the Master System on your Mac. Put a cartridge in and play, look through your library, or take the whole machine apart while it runs.")
                    .font(.title3).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 470, alignment: .leading)
                ButtonRow().padding(.top, 4)
            }
            Spacer(minLength: 0)
            SeaplaneScreen().frame(width: 420, height: 250)
        }
    }

    // MARK: The three parts

    private var consoleCard: some View {
        WelcomeCard(colour: Theme.red, symbol: "gamecontroller", title: "The Console",
                    blurb: "A handheld or a console, whichever the cartridge is for, with the FM sound chip if you like. Play with controllers or the keyboard, or aim a Light Phaser with the mouse. Rewind when it goes wrong.") {
            CardArt()
        } actions: {
            if let g = library.recent.first {
                Button { go { Machine.shared.open(g.url, resume: Machine.shared.hasResume(g.url)) } } label: {
                    Label("Continue \(g.title)", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
                .help("Pick up where you left off")
            }
            Button { if let u = Included.all[0].url { go { Machine.shared.open(u) } } } label: { Label("Try a Demo", systemImage: "sparkles.tv").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
                .help("One of the programs that come with MacGear")
            Button { let m = Machine.shared; m.openGame(); if m.isOn { go {} } } label: { Label("Open a Game…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.80, green: 0.16, blue: 0.20)).controlSize(.large)
                .help("A cartridge: GG, SMS, SG or BIN, zipped or not. Or Z80 source")
        }
    }

    private var gamesCard: some View {
        WelcomeCard(colour: Theme.green, symbol: "books.vertical", title: "Game Library",
                    blurb: "Drag in your games, or a whole folder of them, and they’re sorted, named and ready. With the 8‑Bit Classics, a Top 25 to look out on your shelves.") {
            CoverFan()
        } actions: {
            Button { go { Windows.open(.library) } } label: { Label("Browse Games", systemImage: "gamecontroller").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.08, green: 0.52, blue: 0.27)).controlSize(.large)
        }
    }

    private var debugCard: some View {
        WelcomeCard(colour: Theme.blue, symbol: "ladybug", title: "The Debugger",
                    blurb: "Step forwards, or backwards. Watch memory, look inside video memory, silence a voice, hide the sprites, patch code as it runs, and see which routine is eating the frame.") {
            CodeArt()
        } actions: {
            Button { go { Windows.open(.console); Windows.open(.video) } } label: { Label("Look at Video Memory", systemImage: "square.grid.3x3.square").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
            Button { go { Windows.open(.console); Windows.open(.debugger) } } label: { Label("Open the Debugger", systemImage: "hammer").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.14, green: 0.38, blue: 0.86)).controlSize(.large)
        }
    }

    // MARK: Explore

    private var explore: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Things to Try").font(.headline).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ExploreTile(symbol: "brain", colour: Theme.red, title: "Let an AI drive", detail: "Connect an agent with MCP") { Windows.open(.agentSetup) }
                ExploreTile(symbol: "tram", colour: Theme.green, title: "Watch a train go by", detail: "One background, many speeds") { if let u = Included.all[1].url { go { Machine.shared.open(u) } } }
                ExploreTile(symbol: "scope", colour: Theme.blue, title: "Shoot some clays", detail: "The mouse is a Light Phaser") {
                    if let u = Included.all[2].url { go { Machine.shared.open(u) } }
                }
                ExploreTile(symbol: "gift", colour: Theme.red, title: "What’s new in \(WhatsNew.version)", detail: "Everything in this version", badge: unseen ? "New" : nil) {
                    unseen = false
                    Windows.open(.whatsNew)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("When MacGear opens, show").foregroundStyle(.secondary)
            Picker("When MacGear opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            Spacer()
            Text("Window ▸ Welcome to MacGear brings this back.").font(.callout).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Pieces

private struct WelcomeCard<Art: View, Actions: View>: View {
    let colour: Color
    let symbol: String
    var fallback: String?
    let title: String
    let blurb: String
    @ViewBuilder var art: Art
    @ViewBuilder var actions: Actions
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            art.frame(height: 132).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 8) {
                Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? fallback ?? "square" : symbol).foregroundStyle(colour)
                Text(title).font(.title2.weight(.bold))
            }
            Text(blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(spacing: 8) { actions }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 18).fill(Theme.shell.opacity(hovering ? 1 : 0.75)) }
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(LinearGradient(colors: [colour.opacity(hovering ? 0.9 : 0.4), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(hovering ? 0.5 : 0.25), radius: hovering ? 22 : 10, y: 4)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.snappy(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ExploreTile: View {
    let symbol: String, colour: Color, title: String, detail: String
    var badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(colour).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let badge { Text(badge).font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3).foregroundStyle(.white).background(colour, in: Capsule()) }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(Theme.shell.opacity(hovering ? 1 : 0.65), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(hovering ? colour.opacity(0.7) : Color.white.opacity(0.08), lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.15), value: hovering)
    }
}

private struct HomeBackground: View {
    var body: some View {
        ZStack {
            Theme.coal
            RadialGradient(colors: [Theme.blue.opacity(0.22), .clear], center: UnitPoint(x: 0.95, y: 0), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Theme.red.opacity(0.14), .clear], center: UnitPoint(x: 0, y: 1), startRadius: 0, endRadius: 600)
            RadialGradient(colors: [Theme.green.opacity(0.07), .clear], center: UnitPoint(x: 0.5, y: 0.5), startRadius: 0, endRadius: 500)
        }
        .ignoresSafeArea()
    }
}

/// The buttons there are: Start, and then 1 and 2.
struct ButtonRow: View {
    var size = 20.0
    var body: some View {
        HStack(spacing: size * 0.5) {
            ForEach(["START"], id: \.self) { l in
                VStack(spacing: size * 0.16) {
                    Capsule().fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.24)], startPoint: .top, endPoint: .bottom)).frame(width: size * 1.7, height: size * 0.62)
                    Text(l).font(.system(size: size * 0.38, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                }.offset(y: size * 0.14)
            }
            ForEach(["1", "2"], id: \.self) { l in
                let c = l == "1" ? Theme.red : Theme.blue
                Circle().fill(RadialGradient(colors: [c, c.mix(with: .black, by: 0.4)], center: UnitPoint(x: 0.35, y: 0.25), startRadius: 0, endRadius: size))
                    .frame(width: size * 1.45, height: size * 1.45)
                    .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: size * 0.07) }
                    .overlay { Text(l).font(.system(size: size * 0.66, weight: .heavy, design: .rounded)).foregroundStyle(.white) }
                    .shadow(color: c.opacity(0.35), radius: size * 0.12, y: size * 0.08)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A cartridge, going into a black handheld.
private struct CardArt: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { c in
            let t = c.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Theme.red.opacity(0.55), Theme.blue.opacity(0.30)], startPoint: .topLeading, endPoint: .bottomTrailing)
                cartridge.frame(width: 78, height: 62).shadow(color: .black.opacity(0.5), radius: 6, y: 3).offset(y: -62 + 6 * sin(t * 1.3))
                // The top half of it, from the front
                UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30).fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.10)], startPoint: .top, endPoint: .bottom))
                    .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: [Theme.blue, Theme.green.opacity(0.8)], startPoint: .top, endPoint: .bottom)).frame(width: 104, height: 90).padding(7).background(.black, in: RoundedRectangle(cornerRadius: 8)).padding(.top, 12) }
                    .overlay(alignment: .bottomLeading) { cross.frame(width: 32, height: 32).padding(.leading, 22).padding(.bottom, 12) }
                    .overlay(alignment: .bottomTrailing) { HStack(spacing: 5) { Circle().fill(Theme.red).offset(y: 5); Circle().fill(Theme.blue) }.frame(width: 41, height: 18).padding(.trailing, 18).padding(.bottom, 20) }
                    .frame(width: 256, height: 74)
                    .shadow(color: .black.opacity(0.5), radius: 9, y: -1)
            }
        }
        .accessibilityHidden(true)
    }
    private var cross: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).frame(width: 11)
            RoundedRectangle(cornerRadius: 3).frame(height: 11)
        }.foregroundStyle(Color(white: 0.38))
    }
    private var cartridge: some View {
        RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.18)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 3).fill(Theme.light).frame(height: 36).padding(6)
                    .overlay { HStack(alignment: .bottom, spacing: 4) { ForEach(0..<6) { i in Rectangle().fill([Theme.red, Theme.green, Theme.blue][i % 3]).frame(width: 6, height: [10.0, 18, 13, 24, 16, 8][i]) } } }
            }
    }
}

/// Some covers, fanned out: the user's own, or the Classics'.
private struct CoverFan: View {
    @State private var library = GameLibrary.shared
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.green.opacity(0.40), Theme.blue.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)
            let mine = library.games.filter { library.cover($0) != nil }.prefix(5)
            ForEach(0..<5) { i in
                let place = Double(i) - 2
                Group {
                    if mine.count >= 5 { CoverView(game: mine[i]) } else { DrawnCover(classic: Classic.all[[7, 10, 1, 2, 16][i]]) }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                .rotationEffect(.degrees(place * 9), anchor: .bottom)
                .offset(x: place * 42, y: abs(place) * 7 + 6)
                .zIndex(-abs(place))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Code scrolling past a breakpoint.
private struct CodeArt: View {
    static let code = ["ld      a, :Shoal", "ld      ($FFFF), a", "ld      hl, Shoal", "ld      b, (hl)", "bit     5, (ix+3)", "call    nz, DrawFish", "in      a, ($DC)", "cpl", "and     $3F", "ld      c, $BE", "otir", "djnz    Swim"]
    static let places = [2, 3, 3, 1, 4, 3, 2, 1, 2, 2, 2, 2].reduce(into: [0x41A4]) { $0.append($0.last! + $1) }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.8)) { c in
            let n = Int(c.date.timeIntervalSinceReferenceDate / 0.8)
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Color(red: 0.10, green: 0.17, blue: 0.32), Color(red: 0.05, green: 0.08, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<7) { row in
                        let i = (n + row) % Self.code.count
                        HStack(spacing: 8) {
                            Circle().fill(i == 4 ? Theme.red : .clear).frame(width: 8, height: 8)
                            Text(String(format: "01:%04X", Self.places[i])).foregroundStyle(.white.opacity(0.35))
                            Text(Self.code[i]).foregroundStyle(row == 3 ? Color.black : .white.opacity(0.85)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .background(row == 3 ? Theme.green : .clear)
                    }
                }
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            }
        }
        .accessibilityHidden(true)
    }
}

/// What it was good at: a great many colours for something in your hands,
/// and a background that's scrolled by a different amount on every line.
struct SeaplaneScreen: View {
    private static let across = 100
    private static func land(_ x: Int, _ a: Double, _ b: Double, _ tall: Double) -> Int { max(0, Int((sin(Double(x) * a) + sin(Double(x) * b + 1.7) * 0.7) * tall)) }

    var body: some View {
        HStack(spacing: 0) {
            pad.frame(width: 72)
            picture
            buttons.frame(width: 72)
        }
        .background {
            RoundedRectangle(cornerRadius: 58).fill(LinearGradient(colors: [Color(white: 0.23), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                .overlay { RoundedRectangle(cornerRadius: 58).strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5) }
                .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
        }
        .accessibilityElement()
        .accessibilityLabel("A black handheld, with a seaplane over some islands on its screen")
    }

    private var pad: some View {
        ZStack {
            Circle().fill(.black.opacity(0.35)).frame(width: 56, height: 56)
            Group { RoundedRectangle(cornerRadius: 4).frame(width: 16, height: 46); RoundedRectangle(cornerRadius: 4).frame(width: 46, height: 16) }.foregroundStyle(Color(white: 0.34))
        }.padding(.leading, 6)
    }
    private var buttons: some View {
        VStack(spacing: 20) {
            Capsule().fill(Theme.green).frame(width: 26, height: 9)
            ZStack {
                Circle().fill(Theme.red).frame(width: 27, height: 27).offset(x: -13, y: 13)
                Circle().fill(Theme.blue).frame(width: 27, height: 27).offset(x: 13, y: -7)
            }.shadow(color: .black.opacity(0.5), radius: 2, y: 2)
        }.padding(.trailing, 8)
    }

    private var picture: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { c in
            let t = c.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
            Canvas { g, size in
                let across = Self.across, px = size.width / Double(across), down = Int(size.height / px) + 1, sea = down * 58 / 100
                func dot(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) { g.fill(Path(CGRect(x: Double(x) * px, y: Double(y) * px, width: Double(w) * px + 0.5, height: Double(h) * px + 0.5)), with: .color(c)) }
                // Late afternoon: from deep blue down to pink, three lines to a colour.
                for y in stride(from: 0, to: sea, by: 3) {
                    let f = Double(y) / Double(sea)
                    dot(0, y, across, 3, Color(red: 0.16 + f * 0.84, green: 0.34 + f * 0.34, blue: 0.78 - f * 0.12))
                }
                for (i, cloud) in [(10, 7, 16), (62, 13, 20), (112, 4, 13)].enumerated() {
                    let x = (cloud.0 + 420 - Int(t * (2 + Double(i)))) % 140 - 24
                    for r in 0..<4 { dot(x + (3 - r) * 2 - r % 2, cloud.1 + r, cloud.2 - (3 - r) * 4 + r, 1, .white.opacity(r == 3 ? 0.55 : 0.9)) }
                }
                // Islands, the near ones faster and greener.
                for (speed, a, b, tall, colour, top) in [(4.0, 0.07, 0.17, 8.0, Color(red: 0.42, green: 0.36, blue: 0.62), Color(red: 0.60, green: 0.48, blue: 0.70)), (9, 0.09, 0.23, 6, Color(red: 0.10, green: 0.42, blue: 0.36), Color(red: 0.30, green: 0.72, blue: 0.40))] {
                    for x in 0..<across {
                        let h = Self.land(x + Int(t * speed), a, b, tall)
                        if h > 0 { dot(x, sea - h, 1, h, colour); dot(x, sea - h, 1, max(1, h / 4), top) }
                    }
                }
                // The sea: each line's its own speed, which is the trick.
                for y in sea..<max(sea + 1, down) {
                    let n = y - sea, f = Double(n) / Double(max(1, down - sea)), slide = Int(t * (6 + Double(n) * 2.2))
                    dot(0, y, across, 1, Color(red: 0.08 + (1 - f) * 0.42, green: 0.36 + (1 - f) * 0.24, blue: 0.62 + (1 - f) * 0.12))
                    let every = 17 + (n * 7) % 11, wide = 2 + n / 6
                    for k in 0...across / every + 1 { dot(k * every - (slide + n * 13) % every, y, wide, 1, .white.opacity(n % 3 == 0 ? 0.42 : 0.14)) }
                }
                // The plane, and its reflection
                let x = 38 + Int(sin(t * 0.5) * 9), y = sea - 19 + Int(sin(t * 1.1) * 3)
                dot(x + 3, sea + 8, 20, 1, .black.opacity(0.25)); dot(x + 6, sea + 10, 13, 1, .black.opacity(0.18))
                dot(x, y + 2, 25, 4, Theme.red); dot(x + 2, y + 6, 20, 1, Color(red: 0.62, green: 0.10, blue: 0.16)); dot(x + 1, y + 2, 23, 1, Color(red: 1, green: 0.55, blue: 0.5))
                dot(x - 2, y - 2, 4, 5, Theme.red); dot(x - 3, y - 2, 3, 2, Theme.light)
                dot(x + 13, y, 5, 2, Color(red: 0.70, green: 0.92, blue: 1)); dot(x + 12, y, 1, 2, Theme.red)
                dot(x + 6, y - 3, 16, 2, Theme.light); dot(x + 6, y - 1, 16, 1, Color(white: 0.62)); dot(x + 8, y, 1, 3, Color(white: 0.4)); dot(x + 20, y, 1, 3, Color(white: 0.4))
                dot(x + 8, y + 7, 1, 3, Color(white: 0.4)); dot(x + 18, y + 7, 1, 3, Color(white: 0.4))
                dot(x + 4, y + 10, 20, 2, Theme.light); dot(x + 6, y + 12, 16, 1, Color(white: 0.6))
                let turn = Int(t * 24) % 3; dot(x + 25, y + [0, 2, 1][turn], 1, [8, 4, 6][turn], .white.opacity(0.75))
                var line = 0.0
                while line < size.height { g.fill(Path(CGRect(x: 0, y: line, width: size.width, height: 0.7)), with: .color(.black.opacity(0.12))); line += px }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .padding(.horizontal, 14).padding(.vertical, 18)
        .background(.black, in: RoundedRectangle(cornerRadius: 14))
        .padding(.vertical, 16)
    }
}

/// What MacGear shows when it opens.
enum LaunchScreen: String, CaseIterable, Identifiable {
    case welcome, console, library
    var id: String { rawValue }
    static let key = "launchScreen"
    var title: String {
        switch self {
        case .welcome: "The Welcome Screen"
        case .console: "The Console"
        case .library: "The Game Library"
        }
    }
    static var preference: LaunchScreen { AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome }
    nonisolated static let atLaunch: LaunchScreen = AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome
}

/// With the welcome screen as the opening screen, MacGear's a place to
/// come back to: closing the last other window brings it back, and closing
/// that quits.
@MainActor
enum WelcomeReturn {
    static func start() {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let title = (note.object as? NSWindow)?.title
            MainActor.assumeIsolated {
                guard LaunchScreen.preference == .welcome, !AppSettings.isSelfTest else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !NSApp.windows.contains(where: { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }) else { return }
                    if title == WelcomeScreen.title { NSApp.terminate(nil) } else { Windows.open(.welcome) }
                }
            }
        }
    }
}
