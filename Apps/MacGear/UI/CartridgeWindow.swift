import GearKit
import SwiftUI

/// What's in the console: what sort of thing it is, what's on it, and what's been saved.
struct CartridgeWindow: View {
    @State private var machine = Machine.shared
    @State private var clearing = false

    var body: some View {
        Group {
            if let c = machine.cartridge {
                let j = c.json, sum = j["checksum"] as? JSON
                Form {
                    Section("Cartridge") {
                        LabeledContent("Made for", value: words(j["system"]))
                        if !words(j["author"]).isEmpty { LabeledContent("By", value: words(j["author"])) }
                        LabeledContent("ROM", value: size(j["size"] as? Int ?? 0))
                        LabeledContent("Mapper", value: words(j["mapper"]))
                        if !words(j["region"]).isEmpty { LabeledContent("Its header says", value: words(j["region"])) }
                        if let sum { LabeledContent("Checksum", value: "\(String(format: "%04X", sum["says"] as? Int ?? 0))\(yes(sum["right"]) ? "" : ", which isn’t what it adds up to")") }
                        LabeledContent("CRC", value: words(j["crc"]).uppercased())
                        LabeledContent("File") { Button(c.url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([c.url]) }.buttonStyle(.link).help("Show in Finder") }
                    }
                    Section("Playing in") {
                        LabeledContent("Console", value: machine.console)
                        LabeledContent("Sold in", value: machine.region.capitalized)
                        if let b = j["bios"] as? JSON { LabeledContent("Started by", value: words(b["name"])) }
                    }
                    Section {
                        LabeledContent("Kept in", value: machine.ramURL(c.url).lastPathComponent)
                        HStack {
                            Button("Save a Copy…") { machine.exportRAM() }
                            Button("Load…") { machine.importRAM() }
                            Spacer()
                            Button("Clear…", role: .destructive) { clearing = true }
                        }
                    } header: { Text("Saved Games") } footer: {
                        Text("A few cartridges had memory of their own, with a battery to keep it. It’s written here as the game does it, and put back when it’s next played. The files are .sav: a plain copy of the memory, as other emulators have it.").foregroundStyle(.secondary)
                    }
                }.formStyle(.grouped)
            } else {
                ContentUnavailableView("Nothing in it", systemImage: "gamecontroller", description: Text("Put a cartridge in, and this is where to see what’s on it."))
            }
        }
        .frame(minWidth: 460, minHeight: 420)
        .navigationTitle(machine.isOn ? machine.title : "Game")
        .toolbar { Button { NSWorkspace.shared.open(Machine.savesFolder) } label: { Label("Saves Folder", systemImage: "folder") }.help("Show every game’s saves in the Finder") }
        .confirmationDialog("Clear what this game has saved?", isPresented: $clearing) { Button("Clear", role: .destructive) { machine.clearRAM() } } message: { Text("Everything it’s saved is lost, and it’s switched off and on. This can’t be undone.") }
    }
    private func words(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespaces) }
    private func yes(_ v: Any?) -> Bool { v as? Bool ?? false }
    private func size(_ n: Int) -> String { Int64(n).formatted(.byteCount(style: .memory)) }
}
