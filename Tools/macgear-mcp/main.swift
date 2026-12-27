import Foundation
import GearAgent
import GearKit

let help = """
macgear-mcp: MacGear for AI agents (MCP) and editors (DAP), over standard input and output.

  macgear-mcp --attach        Drive the console in the MacGear window (the app must be open)
  macgear-mcp                 Drive a console of its own, without a window
  macgear-mcp --dap           Be a debug adapter, for VS Code and other editors
  macgear-mcp --dap --attach  …debugging in the MacGear window

  --bios FILE                Start from this BIOS. None’s needed
                             (without --attach: the app has its own setting)
"""

var arguments = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

var setup = Setup()
if let i = arguments.firstIndex(of: "--bios") {
    guard i + 1 < arguments.count else { fail("--bios needs a file.") }
    setup.bios = ["gamegear": arguments[i + 1], "mastersystem": arguments[i + 1]]
    do {
        guard let r = try Gear.command("bios", ["path": arguments[i + 1]]) as? JSON, r["valid"] as? Bool == true else { fail("“\(arguments[i + 1])” isn’t a BIOS.") }
    } catch { fail(error.localizedDescription) }
    arguments.removeSubrange(i...i + 1)
}

if arguments.contains("--help") || arguments.contains("-h") {
    print(help)
} else if let odd = arguments.first(where: { !["--attach", "--dap"].contains($0) }) {
    fail("There’s no “\(odd)” option.\n\n\(help)")
} else if arguments.contains("--attach"), arguments.contains("--dap") {
    do { try DAPRelay.run() } catch { fail(error.localizedDescription) }
} else if arguments.contains("--attach") {
    MCPServer(tools: AppConnection(), instructions: agentInstructions).run()
} else if arguments.contains("--dap") {
    DAPServer(machine: HeadlessMachine(setup: setup)).run()
} else {
    MCPServer(tools: GearTools(machine: HeadlessMachine(setup: setup)), instructions: agentInstructions).run()
}
