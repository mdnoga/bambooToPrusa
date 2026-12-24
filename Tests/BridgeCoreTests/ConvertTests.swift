import Foundation
import Testing
@testable import BridgeCore

@Suite struct ConvertTests {
    struct Out { let notes: [String], model: String, parts: String, config: [String: String], zip: ZipReader }
    func run(_ s: Sample) throws -> Out {
        let r = try Converter.convert(s.data(), profiles: fakeProfiles()), z = try ZipReader(data: r.data)
        func text(_ n: String) throws -> String { String(decoding: try z.read(n) ?? Data(), as: UTF8.self) }
        var c: [String: String] = [:]
        for l in try text("Metadata/Slic3r_PE.config").split(separator: "\n") {
            let kv = l.dropFirst(2).components(separatedBy: " = "); if kv.count > 1 { c[kv[0]] = kv[1] }
        }
        return Out(notes: r.notes, model: try text("3D/3dmodel.model"), parts: try text("Metadata/Slic3r_PE_model.config"), config: c, zip: z)
    }
    func items(_ m: String) throws -> [[Double]] {
        var r: [[Double]] = []
        try XMLScanner.scan(Data(m.utf8), start: { if $0.isNamed("item") { r.append($0.attr("transform")!.split(separator: " ").map { Double($0)! }) } })
        return r
    }

    @Test func combinesPartsAndSettings() throws {
        let o = try run(.twoParts)
        #expect(o.notes == [])
        #expect(o.config["perimeters"] == "4"); #expect(o.config["fill_density"] == "25%"); #expect(o.config["layer_height"] == "0.16")
        #expect(o.config["temperature"] == "225"); #expect(o.config["start_gcode"] == "PRUSA_START"); #expect(o.config["print_settings_id"] == "0.15mm BALANCED @X")
        #expect(o.model.contains("<vertex x=\"25.0\" y=\"25.0\" z=\"20.0\"/>")) // Second part, moved by its component.
        #expect(o.parts.contains("firstid=\"12\" lastid=\"23\"")); #expect(o.parts.contains("firstid=\"24\" lastid=\"35\""))
        #expect(o.parts.contains("value=\"ParameterModifier\"")); #expect(o.parts.contains("key=\"perimeters\" value=\"6\"")); #expect(o.parts.contains("key=\"fill_density\" value=\"60%\""))
    }
    @Test func nothingFromTheBambuMachineLeaks() throws {
        for s in [Sample.twoParts, .plates, .vase, .extremes] {
            let o = try run(s), all = o.config.values.joined(separator: " ") + o.parts
            for bad in ["999", "299", "BAMBU"] { #expect(!all.contains(bad)) }
        }
    }
    @Test func paintPlatesAndHeights() throws {
        let o = try run(.plates)
        for k in ["custom_supports=\"4\"", "custom_seam=\"4\"", "fuzzy_skin=\"4\"", "mmu_segmentation=\"8\""] { #expect(o.model.contains("slic3rpe:" + k)) }
        let t = try items(o.model)
        // 20 mm boxes centered on bed 1, and on bed 2 one stride to the right.
        #expect(abs(t[0][9] - 115) < 0.001); #expect(abs(t[0][10] - 100) < 0.001)
        #expect(abs(t[1][9] - (115 + 250 + 99.9)) < 0.05); #expect(abs(t[1][10] - 100) < 0.001)
        let codes = String(decoding: try o.zip.read("Metadata/Prusa_Slicer_custom_gcode_per_print_z.xml")!, as: UTF8.self)
        #expect(codes.contains("print_z=\"5.16\" type=\"0\" extruder=\"1\" color=\"#FF0000\"")); #expect(!codes.contains("M400"))
        let heights = String(decoding: try o.zip.read("Metadata/Slic3r_PE_layer_heights_profile.txt")!, as: UTF8.self)
        #expect(heights.contains("20.0;0.3")) // 0.5 clamped.
        let ranges = String(decoding: try o.zip.read("Metadata/Prusa_Slicer_layer_config_ranges.xml")!, as: UTF8.self)
        #expect(ranges.contains("opt_key=\"perimeters\">3")); #expect(ranges.contains("opt_key=\"layer_height\">0.16"))
        #expect(ranges.contains("opt_key=\"extruder\">0")) // Missing extruder makes PrusaSlicer hang on close.
        #expect(o.notes.contains { $0.contains("one color") }); #expect(o.notes.contains { $0.contains("Custom G-code") })
    }
    @Test func reportsWhatChanged() throws {
        let o = try run(.extremes)
        #expect(o.config["layer_height"] == "0.3"); #expect(o.config["fill_pattern"] == "rectilinear")
        #expect(o.notes.contains { $0.contains("tree support wall count") && !$0.contains("speed") })
    }
    @Test func rearrangesPlatesThatDontFit() throws {
        let o = try run(.bigPlate), t = try items(o.model)
        #expect(o.notes.contains { $0.contains("rearranged") })
        #expect(t.count == 4)
        #expect(t.filter { $0[9] >= 0 && $0[9] + 110 <= 250 && $0[10] >= 0 && $0[10] + 110 <= 220 }.count == 2)
    }
    @Test func reportsOversizeObject() throws {
        var s = Sample(); s.add("Slab", parts: [(Sample.box(300, 50, 5), "0 0 0", "normal_part", "")], at: ["0 0 0"], plate: 1)
        #expect(try run(s).notes.contains { $0.contains("Slab") && $0.contains("too large") })
    }
    @Test func worksWithoutSettings() throws {
        let o = try run(.bare)
        #expect(o.config["perimeters"] == "2"); #expect(o.notes.contains { $0.contains("no print settings") })
    }
    @Test func bedGridMatchesPrusaSlicer() throws {
        let l = try BedLayout(bedShape: "0x0,250x0,250x220,0x220"), sx = l.offset(bed: 1).0
        #expect(abs(sx - 349.9) < 0.1)
        // index2grid_coords: 1→(1,0) 2→(0,1) 3→(1,1) 4→(2,0) 5→(2,1) 6→(0,2) 7→(1,2) 8→(2,2)
        let grid = (0...8).map { b -> [Int] in let o = l.offset(bed: b); return [Int((o.0 / sx).rounded()), Int((o.1 / (sx - 30)).rounded())] }
        #expect(grid == [[0, 0], [1, 0], [0, 1], [1, 1], [2, 0], [2, 1], [0, 2], [1, 2], [2, 2]])
    }
    /// Writes the samples so scripts/slice-check.sh can slice them with the real PrusaSlicer.
    @Test func writeSamples() throws {
        guard let dir = ProcessInfo.processInfo.environment["SAMPLES_DIR"] else { return }
        for (n, s) in ["twoParts": Sample.twoParts, "plates": .plates, "vase": .vase, "extremes": .extremes, "bigPlate": .bigPlate, "bare": .bare, "swap": .swap, "overhang": .overhang] {
            try s.data().write(to: URL(fileURLWithPath: dir).appendingPathComponent(n + ".3mf"))
        }
    }

    /// Saved projects get shared, so a printer's address and login must never be in them.
    @Test func leavesOutPrinterLogin() throws {
        var p = fakeProfiles(), checked: [String] = []
        let resolve = p.resolve
        p.resolve = { try resolve($0, $1) + [("print_host", "10.0.0.5"), ("printhost_apikey", "KEY-SECRET"), ("printhost_password", "PASS-SECRET"), ("printhost_user", "USER-SECRET")] }
        p.validate = { checked += $0.map(\.0); return nil }
        let z = try ZipReader(data: Converter.convert(Sample.twoParts.data(), profiles: p).data)
        let config = String(decoding: try z.read("Metadata/Slic3r_PE.config") ?? Data(), as: UTF8.self)
        #expect(config.contains("perimeters = 4"))
        #expect(!config.contains("SECRET")); #expect(!config.contains("10.0.0.5"))
        #expect(!checked.contains { $0.hasPrefix("print_host") || $0.hasPrefix("printhost_") })
    }

    /// Objects that repeat each other multiply: 6 levels of 10 is a million parts from a tiny file.
    @Test(arguments: [false, true]) func stopsRunawayNesting(hasTriangles: Bool) {
        var s = Sample.twoParts
        let empty = "<mesh><vertices><vertex x=\"0\" y=\"0\" z=\"0\"/></vertices><triangles/></mesh>"
        s.bodies += "<object id=\"9000\" type=\"model\">\(hasTriangles ? Sample.box(1, 1, 1) : empty)</object>"
        for level in 1...6 {
            let c = String(repeating: "<component objectid=\"\(8999 + level)\"/>", count: 10)
            s.bodies += "<object id=\"\(9000 + level)\" type=\"model\"><components>\(c)</components></object>"
        }
        s.build += "<item objectid=\"9006\"/>"
        do { _ = try BambuProject(s.data()); Issue.record("Accepted a runaway file") }
        catch { #expect("\(error)".contains("too large")) }
    }

    /// Paint and names are written again for every copy of a part, so they count toward the limit.
    @Test(arguments: ["paint", "name", "neither"]) func stopsRunawayOutput(long: String) throws {
        let text = String(repeating: "8", count: 100_000), mesh = Mesh()
        mesh.vertices = [0, 0, 0, 1, 0, 0, 0, 1, 0]; mesh.triangles = [0, 1, 2]
        if long == "paint" { mesh.paint[0] = " slic3rpe:custom_seam=\"\(text)\"" }
        let w = PrusaProjectWriter(version: "2.9.8")
        w.maxBytes = 1_000_000
        w.beginObject(id: 1, name: "x", settings: [:])
        var added = 0
        do {
            for _ in 0..<50 { try w.addPart(BambuPart(mesh: mesh, transform: Transform(), id: 1), name: long == "name" ? text : "x", kind: "ModelPart", settings: [:]); added += 1 }
        } catch { #expect("\(error)".contains("too large")) }
        #expect(long == "neither" ? added == 50 : added < 10)
    }
}
