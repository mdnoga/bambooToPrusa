import BridgeCore
import Foundation

// Usage: bridge-cli input.3mf output.3mf
let args = CommandLine.arguments
guard args.count == 3 else { print("Usage: bridge-cli input.3mf output.3mf"); exit(2) }
do {
    let r = try Converter.convert(Data(contentsOf: URL(fileURLWithPath: args[1])), profiles: PrusaSlicerInstall.loadProfiles())
    try r.data.write(to: URL(fileURLWithPath: args[2]))
    r.notes.forEach { print("- \($0)") }
} catch { print("Error: \(error.localizedDescription)"); exit(1) }
