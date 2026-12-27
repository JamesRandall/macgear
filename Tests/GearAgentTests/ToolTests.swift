import Foundation
import GearKit
import Testing
@testable import GearAgent

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let minnow = root.appendingPathComponent("resources/programs/Minnow.gg.asm").path

private func tools(_ open: Bool = true) throws -> GearTools {
    let t = GearTools(machine: HeadlessMachine())
    if open { #expect(t.call("open", ["path": minnow])["isError"] == nil) }
    return t
}
private func text(_ r: [String: Any]) -> String {
    (r["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
}

@Test func everyToolHasAGoodSchema() throws {
    let l = try tools(false).toolList
    #expect(Set(l.map { $0["name"] as! String }).count == l.count)
    #expect(JSONSerialization.isValidJSONObject(l))
    for t in l {
        let s = t["inputSchema"] as! [String: Any], p = s["properties"] as! [String: Any]
        for r in s["required"] as! [String] { #expect(p[r] != nil, "\(t["name"]!) requires \(r)") }
    }
}

@Test func debugsAProgram() throws {
    let t = try tools()
    #expect(text(t.call("run", ["seconds": 1.007])).contains("frame"))
    // A little loop in memory, that counts in B.
    #expect(t.call("assemble", ["address": "$DE00", "source": "ld b, 0\nloop: inc b\njr loop", "write": true])["isError"] == nil)
    _ = t.call("add_symbol", ["name": "counting", "address": 0xDE02])
    _ = t.call("set_register", ["name": "pc", "value": "$DE00"])
    _ = t.call("add_breakpoint", ["address": "counting", "condition": "b == 9"])
    let r = text(t.call("continue", [:]))
    #expect(r.contains("counting"), "\(r)")
    #expect(text(t.call("evaluate", ["expression": "b"])).contains("9"))
    #expect(text(t.call("disassemble", ["count": 1])).contains("inc"))
    #expect(t.call("step_back", ["count": 2])["isError"] == nil)
    #expect(text(t.call("evaluate", ["expression": "b"])).contains("8"))
    let shot = (t.call("screenshot", [:])["content"] as! [[String: Any]])[0]
    #expect(Data(base64Encoded: shot["data"] as! String)!.starts(with: [0x89, 0x50, 0x4E, 0x47]))
}

@Test func mistakesAreExplained() throws {
    let t = try tools()
    for (n, a) in [("nope", [:]), ("press", ["buttons": ["fire"]]), ("open", [:]), ("open", ["path": "/nowhere.gg"]), ("evaluate", ["expression": "1 +"])] as [(String, [String: Any])] {
        let r = t.call(n, a)
        #expect(r["isError"] as? Bool == true && !text(r).isEmpty, "\(n)")
    }
}

@Test func needsAGame() throws {
    let r = try tools(false).call("run", ["seconds": 1])
    #expect(r["isError"] as? Bool == true && text(r).contains("no game in"))
}
