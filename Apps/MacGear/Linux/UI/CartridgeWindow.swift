import GearKit
import CGtk
import Foundation

/// What's in the console: what sort of thing it is, what's on it, and what's been saved.
@MainActor
enum CartridgeWindow {
    private static var m: Machine { .shared }

    static func make() -> Window {
        let bin = Bin()
        let bar = HeaderBar().end(Button(icon: "folder-symbolic") { Platform.open(Machine.savesFolder) }.tooltip("Show every game’s saves"))
        let w = toolWindow("Game", 560, 620, header: bar, bin.expand())
        w.track {
            w.title = m.isOn ? m.title : "Game"
            bin.child = m.cartridge.map(page) ?? StatusPage(icon: "applications-games-symbolic", title: "Nothing in it", description: "Put a cartridge in, and this is where to see what’s on it.")
        }
        return w
    }

    private static func fact(_ n: String, _ v: String) -> ActionRow { ActionRow(n, subtitle: v).property().subtitleSelectable() }

    private static func page(_ c: Machine.Cartridge) -> Widget {
        let j = c.json, sum = j["checksum"] as? JSON
        return PreferencesPage {
            PreferencesGroup(title: "Cartridge") {
                fact("Made for", words(j["system"]))
                if !words(j["author"]).isEmpty { fact("By", words(j["author"])) }
                fact("ROM", size(j["size"] as? Int ?? 0))
                fact("Mapper", words(j["mapper"]))
                if !words(j["region"]).isEmpty { fact("Its header says", words(j["region"])) }
                if let sum { fact("Checksum", String(format: "%04X", sum["says"] as? Int ?? 0) + (sum["right"] as? Bool ?? false ? "" : ", which isn’t what it adds up to")) }
                fact("CRC", words(j["crc"]).uppercased())
                fact("File", c.url.lastPathComponent).suffix(Button(icon: "folder-open-symbolic") { Platform.reveal(c.url) }.style("flat").align(vertical: GTK_ALIGN_CENTER).tooltip("Show in Files"))
            }
            PreferencesGroup(title: "Playing in") {
                fact("Console", m.console)
                fact("Sold in", m.region.capitalized)
                if let b = j["bios"] as? JSON { fact("Started by", words(b["name"])) }
            }
            PreferencesGroup(title: "Saved Games", description: "A few cartridges had memory of their own, with a battery to keep it. It’s written here as the game does it, and put back when it’s next played. The files are .sav: a plain copy of the memory, as other emulators have it.") {
                fact("Kept in", m.ramURL(c.url).lastPathComponent)
                ButtonRow("Save a Copy…") { m.exportRAM() }
                ButtonRow("Load…") { m.importRAM() }
                ButtonRow("Clear…") {
                    Ask.confirm("Clear what this game has saved?", "Everything it’s saved is lost, and it’s switched off and on. This can’t be undone.", "_Clear") { m.clearRAM() }
                }.style("destructive-action")
            }
        }
    }
    private static func words(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespaces) }
    private static func size(_ n: Int) -> String { n >= 1 << 20 ? "\((Double(n) / Double(1 << 20)).formatted(.number.precision(.fractionLength(0...1)))) MB" : n >= 1024 ? "\(n / 1024) KB" : "\(n) bytes" }
}
