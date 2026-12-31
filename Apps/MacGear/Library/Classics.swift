import Foundation

/// MacGear's Top 25: what to look out on your shelves. It's a guide, not
/// a shop: each lights up when your own copy of it is in the library.
struct Classic: Identifiable, Hashable {
    let rank: Int
    let title: String
    let year: Int
    let developer: String
    let genre: String
    let blurb: String
    /// What else it's been called: elsewhere, or by whoever named the file.
    var also: [String] = []
    let hue: Double
    var pad = "a two-button pad"
    /// What else it takes
    var needs = ""
    var id: Int { rank }

    private static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "&", with: "and").filter { $0.isLetter || $0.isNumber } }
    private static let byName: [String: Classic] = Dictionary(all.flatMap { c in ([c.title] + c.also).map { (plain($0), c) } }, uniquingKeysWith: { a, _ in a })

    /// By a file's name
    static func matching(title: String) -> Classic? { byName[plain(title)] }

    static let all: [Classic] = [
        .init(rank: 1, title: "Phantasy Star", year: 1987, developer: "Sega", genre: "Role-playing", blurb: "Three planets, a sister’s revenge, and dungeons that glide past in three dimensions. Far bigger than anyone thought the console could hold. The Japanese one’s music is on the FM chip.", hue: 0.62, needs: "a Master System"),
        .init(rank: 2, title: "Wonder Boy III: The Dragon’s Trap", year: 1989, developer: "Westone", genre: "Action adventure", blurb: "You’ve been cursed, so you’re a lizard. And then a mouse, a piranha, a lion and a hawk, each with somewhere only they can go.", also: ["Wonder Boy III: The Dragon's Trap", "Wonder Boy III - The Dragon's Trap", "Wonder Boy - The Dragon's Trap", "Dragon's Trap", "The Dragon's Trap"], hue: 0.33),
        .init(rank: 3, title: "Sonic the Hedgehog", year: 1991, developer: "Ancient", genre: "Platform", blurb: "Not the big console’s game made smaller, but one of its own: a bridge, a jungle, and emeralds that are hidden in the scenery. Music by Yuzo Koshiro.", also: ["Sonic The Hedgehog"], hue: 0.61),
        .init(rank: 4, title: "The G.G. Shinobi", year: 1991, developer: "Sega", genre: "Action", blurb: "Rescue four other ninjas in any order you like, then use what each of them’s good at. The best argument for having a Game Gear in your bag.", also: ["The GG Shinobi", "G.G. Shinobi, The", "GG Shinobi, The", "GG Shinobi"], hue: 0.0, needs: "a Game Gear"),
        .init(rank: 5, title: "Alex Kidd in Miracle World", year: 1986, developer: "Sega", genre: "Platform", blurb: "A boy with enormous fists, who settles his differences by scissors, paper, stone. For many people it was simply inside the console.", hue: 0.98, needs: "a Master System"),
        .init(rank: 6, title: "Land of Illusion Starring Mickey Mouse", year: 1992, developer: "Sega", genre: "Platform", blurb: "A stolen crystal, and a storybook land to look for it in. As handsome as anything on the machine, and kind to small players.", also: ["Land of Illusion"], hue: 0.12),
        .init(rank: 7, title: "Shining Force: The Sword of Hajya", year: 1994, developer: "Sonic! Software Planning", genre: "Strategy", blurb: "A small army that you grow fond of, one square at a time. Shining Force Gaiden II in Japan.", also: ["Shining Force - The Sword of Hajya", "Shining Force II - The Sword of Hajya", "Shining Force Gaiden II", "Shining Force Gaiden II - Jashin no Kakusei"], hue: 0.08, needs: "a Game Gear"),
        .init(rank: 8, title: "Fantasy Zone", year: 1986, developer: "Sega", genre: "Shooter", blurb: "A little winged ship, pastel hills, and a shop that floats down with something bigger to buy. Go either way.", hue: 0.88, needs: "a Master System"),
        .init(rank: 9, title: "Gunstar Heroes", year: 1995, developer: "M2", genre: "Action", blurb: "It shouldn’t fit, and there it is: throwing, sliding, two guns at once, and bosses that fold up into one another. Only sold in Japan.", hue: 0.05, needs: "a Game Gear"),
        .init(rank: 10, title: "Castle of Illusion Starring Mickey Mouse", year: 1990, developer: "Sega", genre: "Platform", blurb: "Toys, cakes and clockwork, in rooms that aren’t quite the same as the big console’s. Bounce on everything.", also: ["Castle of Illusion"], hue: 0.75),
        .init(rank: 11, title: "Power Strike II", year: 1993, developer: "Compile", genre: "Shooter", blurb: "A brass and canvas sort of future, and more on the screen than seems reasonable. Never sold in Japan or America, and rare everywhere else. The Game Gear’s is a different game.", also: ["Power Strike 2"], hue: 0.55, needs: "a Master System"),
        .init(rank: 12, title: "Sonic Triple Trouble", year: 1994, developer: "Aspect", genre: "Platform", blurb: "The best of the Game Gear’s own Sonics. Tails flies, and Nack the Weasel is after the same emeralds as you.", also: ["Sonic The Hedgehog - Triple Trouble", "Sonic & Tails 2"], hue: 0.58, needs: "a Game Gear"),
        .init(rank: 13, title: "R-Type", year: 1988, developer: "Compile", genre: "Shooter", blurb: "The arcade game, very nearly whole, on a console that had no business doing it. There’s even a stage that the arcade hadn’t.", hue: 0.54, needs: "a Master System"),
        .init(rank: 14, title: "Defenders of Oasis", year: 1992, developer: "Sega", genre: "Role-playing", blurb: "A prince, a thief and a genie, in an Arabian Nights where most games would have put another castle. Shadam Crusader in Japan.", also: ["Shadam Crusader", "Shadam Crusader - Harukanaru Oukoku"], hue: 0.11, needs: "a Game Gear"),
        .init(rank: 15, title: "GG Aleste", year: 1991, developer: "Compile", genre: "Shooter", blurb: "Fast, smooth and always giving you something bigger to fire, on a screen the size of a matchbox. Only sold in Japan.", also: ["G.G. Aleste"], hue: 0.6, needs: "a Game Gear"),
        .init(rank: 16, title: "Golvellius", year: 1988, developer: "Compile", genre: "Action adventure", blurb: "Valleys full of holes with somebody in each of them, usually selling something. Good company for a rainy week.", also: ["Golvellius - Valley of Doom", "Golvellius: Valley of Doom"], hue: 0.3, needs: "a Master System"),
        .init(rank: 17, title: "Out Run", year: 1987, developer: "Sega", genre: "Driving", blurb: "A red car, a passenger, and the sea on one side. The FM chip makes something splendid of the radio.", also: ["OutRun"], hue: 0.02, needs: "a Master System"),
        .init(rank: 18, title: "Micro Machines", year: 1993, developer: "Codemasters", genre: "Driving", blurb: "Tiny cars on a breakfast table, among the cereal. It’s on a mapper of Codemasters’ own, that MacGear knows about.", hue: 0.15),
        .init(rank: 19, title: "Master of Darkness", year: 1993, developer: "SIMS", genre: "Action", blurb: "London, fog, and Dracula. If you’ve finished the famous one with the whip, this is what to play next.", also: ["Vampire - Master of Darkness", "Vampire: Master of Darkness", "In the Wake of Vampire"], hue: 0.78),
        .init(rank: 20, title: "Ys: The Vanished Omens", year: 1988, developer: "Sega", genre: "Role-playing", blurb: "A red-haired swordsman, who fights by running into things, and it works. With one of the best tunes on the machine.", also: ["Ys - The Vanished Omens", "Ys"], hue: 0.0, needs: "a Master System"),
        .init(rank: 21, title: "Psycho Fox", year: 1989, developer: "Vic Tokai", genre: "Platform", blurb: "A fox who can be a hippo, a monkey or a tiger, with a bird to throw at people. Slippery, and very funny.", hue: 0.07, needs: "a Master System"),
        .init(rank: 22, title: "Golden Axe Warrior", year: 1991, developer: "Sega", genre: "Action adventure", blurb: "A sword, an axe, nine labyrinths and a great many bushes to cut down. It knows exactly which game it wants to be.", hue: 0.13, needs: "a Master System"),
        .init(rank: 23, title: "Columns", year: 1990, developer: "Sega", genre: "Puzzle", blurb: "Three jewels at a time, for as long as you can. It came with a great many Game Gears, and wore out their batteries.", hue: 0.83),
        .init(rank: 24, title: "Tails Adventure", year: 1995, developer: "Aspect", genre: "Action adventure", blurb: "No rush for once: Tails explores some islands on his own, with a bag of bombs, and a little submarine.", also: ["Tails Adventures"], hue: 0.1, needs: "a Game Gear"),
        .init(rank: 25, title: "Safari Hunt", year: 1986, developer: "Sega", genre: "Shooting gallery", blurb: "Ducks, rabbits, and an armadillo in a hurry. For the Light Phaser, which here is your mouse. It was often two games on one cartridge.", also: ["Hang-On & Safari Hunt", "Hang On & Safari Hunt", "Safari Hunt & Hang-On"], hue: 0.36, pad: "a Light Phaser", needs: "a Master System"),
    ]
}

/// A program that comes with MacGear.
struct Included: Identifiable {
    let file: String, title: String, detail: String, about: String, hue: Double
    /// It's for the Light Phaser, so the mouse becomes one.
    var aims = false
    var id: String { file }
    var url: URL? { AppSettings.resource("programs/\(file)") }
    static let all: [Included] = [
        .init(file: "Minnow.gg.asm", title: "Minnow", detail: "Game · Game Gear", about: "You’re a small fish. Eat what’s smaller, keep away from what isn’t, and grow. Start begins, and 1 or 2’s a burst of speed. The best score’s kept.", hue: 0.52),
        .init(file: "Sleeper.sms.asm", title: "Sleeper", detail: "Demo · Master System", about: "A train going by, and the country behind it at different speeds, all from one background. Up and down turn the hours, 1’s the whistle, and the tune’s for the FM sound chip.", hue: 0.66),
        .init(file: "Clay.sms.asm", title: "Clay", detail: "Game · Master System", about: "Two barrels and ten clays, and then ten faster ones. It’s for the Light Phaser, which is your mouse: click to fire. Or a pad will do.", hue: 0.36, aims: true),
        .init(file: "Hello.sg.asm", title: "Hello", detail: "Demo · SG-1000", about: "What the first of the family could do, in fifteen colours: big letters, some balloons to blow about, and a tune on three voices.", hue: 0.99),
    ]
}
