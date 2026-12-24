import Foundation

public struct PrintChoice: Equatable { public let name: String, filaments: [String] }

/// The presets PrusaSlicer has selected, and the ones that work with that printer.
public struct PrusaProfiles {
    public var printer: String, selectedPrint: String, selectedFilament: String
    public var prints: [PrintChoice]
    public var version: String
    /// Returns PrusaSlicer's complete settings for a print and filament preset, in order.
    public var resolve: (_ print: String, _ filament: String) throws -> [(String, String)]
    /// Asks PrusaSlicer to check settings. Returns its complaint, or nil when they are valid.
    public var validate: ([(String, String)]) throws -> String? = { _ in nil }

    static func layerHeight(of name: String) -> Double? {
        guard let r = name.range(of: #"^\d+(\.\d+)?(?=\s?mm)"#, options: .regularExpression) else { return nil }
        return Double(name[r])
    }

    /// Nearest layer height; ties prefer BALANCED, then the preset already selected.
    public func choosePrint(layerHeight: Double?) -> PrintChoice {
        let selected = prints.first { $0.name == selectedPrint } ?? PrintChoice(name: selectedPrint, filaments: [])
        guard let h = layerHeight else { return selected }
        func score(_ p: PrintChoice) -> (Double, Int) {
            let d = (abs((Self.layerHeight(of: p.name) ?? 99) - h) * 1000).rounded()
            return (d, p.name.contains("BALANCED") ? 0 : p.name == selectedPrint ? 1 : 2)
        }
        return prints.min { score($0) < score($1) } ?? selected
    }

    public func chooseFilament(type: String?, from available: [String]) -> (name: String, note: String?) {
        guard let type = type?.uppercased(), !type.isEmpty else { return (selectedFilament, nil) }
        func isType(_ name: String) -> Bool { name.uppercased().components(separatedBy: "@")[0].split(separator: " ").contains(Substring(type)) }
        if isType(selectedFilament) { return (selectedFilament, nil) }
        let matches = available.filter(isType)
        if let m = matches.first(where: { $0.hasPrefix("Generic") }) ?? matches.first { return (m, nil) }
        return (selectedFilament, "The designer used \(type), which has no matching filament set up in PrusaSlicer. \"\(selectedFilament)\" is selected instead, so check it before printing.")
    }
}

public enum PrusaSlicerInstall {
    public static let app = URL(fileURLWithPath: "/Applications/PrusaSlicer.app")
    static var binary: URL { app.appendingPathComponent("Contents/MacOS/PrusaSlicer") }

    public static func loadProfiles() throws -> PrusaProfiles {
        guard FileManager.default.isExecutableFile(atPath: binary.path) else { throw BridgeError("PrusaSlicer isn't in your Applications folder.") }
        let ini = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PrusaSlicer/PrusaSlicer.ini")
        guard let text = try? String(contentsOf: ini, encoding: .utf8) else { throw BridgeError("Open PrusaSlicer once and choose your printer, then try again.") }
        var section = "", presets: [String: String] = [:], version = "2.9.0"
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") { section = String(line); continue }
            let kv = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            if section == "[presets]" { presets[kv[0]] = kv[1] } else if section.isEmpty, kv[0] == "version" { version = kv[1] }
        }
        guard let printer = presets["printer"], let print = presets["print"], let filament = presets["filament"], !printer.isEmpty else {
            throw BridgeError("Open PrusaSlicer once and choose your printer, then try again.")
        }
        let json = try run(["--query-print-filament-profiles", "--printer-profile", printer], outputFlag: "--output", ext: "json")
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let list = root["print_profiles"] as? [[String: Any]] else {
            throw BridgeError("PrusaSlicer didn't return its profiles for \"\(printer)\".")
        }
        let user = root["user_print_profiles"] as? [[String: Any]] ?? []
        let prints = (list + user).compactMap { p in (p["name"] as? String).map { PrintChoice(name: $0, filaments: p["filament_profiles"] as? [String] ?? []) } }
        var profiles = PrusaProfiles(printer: printer, selectedPrint: print, selectedFilament: filament, prints: prints, version: version) { print, filament in
            let data = try run(["--printer-profile", printer, "--print-profile", print, "--material-profile", filament], outputFlag: "--save", ext: "ini")
            return parseINI(String(decoding: data, as: UTF8.self))
        }
        profiles.validate = validate
        return profiles
    }

    public static func validate(_ config: [(String, String)]) throws -> String? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mw2prusa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ini = dir.appendingPathComponent("in.ini"), log = dir.appendingPathComponent("log.txt")
        try Data(config.map { "\($0.0) = \($0.1)\n" }.joined().utf8).write(to: ini)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let status = try launch(["--load", ini.path, "--save", dir.appendingPathComponent("out.ini").path], output: handle)
        return status == 0 ? nil : (try? String(contentsOf: log, encoding: .utf8)) ?? "unknown error"
    }

    static func parseINI(_ text: String) -> [(String, String)] {
        text.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#"), let eq = line.range(of: " =") else { return nil }
            return (String(line[..<eq.lowerBound]), line[eq.upperBound...].trimmingCharacters(in: .whitespaces))
        }
    }

    private static func run(_ args: [String], outputFlag: String, ext: String) throws -> Data {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mw2prusa-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try launch(args + [outputFlag, out.path], output: .nullDevice)
        guard let data = try? Data(contentsOf: out), !data.isEmpty else { throw BridgeError("PrusaSlicer couldn't provide its profile settings.") }
        return data
    }

    private static func launch(_ args: [String], output: FileHandle) throws -> Int32 {
        let p = Process()
        p.executableURL = binary
        p.arguments = args
        p.standardOutput = output
        p.standardError = output
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        try p.run()
        if done.wait(timeout: .now() + 60) == .timedOut { p.terminate(); throw BridgeError("PrusaSlicer took too long to answer.") }
        return p.terminationStatus
    }
}
