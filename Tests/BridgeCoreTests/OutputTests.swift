import Foundation
import Testing
@testable import BridgeCore

@Test func neverOverwrites() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try OutputFile.save(Data("1".utf8), name: "x", in: dir), b = try OutputFile.save(Data("2".utf8), name: "x", in: dir)
    #expect(a.lastPathComponent == "x.3mf"); #expect(b.lastPathComponent == "x 2.3mf")
    #expect(try Data(contentsOf: a) == Data("1".utf8))
}

@Test func usesChosenFolderAndFallsBack() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let chosen = root.appendingPathComponent("Models"), fallback = root.appendingPathComponent("Default")
    // Missing: use the fallback, say so, and don't create the chosen folder.
    let a = try OutputFile.save(Data(), name: "x", chosen: chosen, fallback: fallback)
    #expect(a.url.path == fallback.appendingPathComponent("x.3mf").path); #expect(a.note?.contains("Models") == true)
    #expect(!fm.fileExists(atPath: chosen.path))
    try fm.createDirectory(at: chosen, withIntermediateDirectories: true)
    let b = try OutputFile.save(Data(), name: "x", chosen: chosen, fallback: fallback)
    #expect(b.url.path == chosen.appendingPathComponent("x.3mf").path); #expect(b.note == nil)
    // Read-only.
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: chosen.path)
    let c = try OutputFile.save(Data(), name: "y", chosen: chosen, fallback: fallback)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chosen.path)
    #expect(c.url.path == fallback.appendingPathComponent("y.3mf").path); #expect(c.note != nil)
}

@Test func remembersFolder() {
    let name = "test-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    #expect(OutputFile.folder(in: d) == OutputFile.defaultFolder)
    OutputFile.setFolder(URL(fileURLWithPath: "/tmp/Models"), in: d)
    #expect(OutputFile.folder(in: d).path == "/tmp/Models")
    OutputFile.setFolder(OutputFile.defaultFolder, in: d)
    #expect(d.string(forKey: "saveFolder") == nil)
}
