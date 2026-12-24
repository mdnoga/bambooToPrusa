import Foundation
@testable import BridgeCore

/// Builds Bambu Studio style 3MF files.
struct Sample {
    var settings: [String: Any]? = [
        "layer_height": "0.16", "initial_layer_print_height": "0.2", "wall_loops": "4", "sparse_infill_density": "25%",
        "sparse_infill_pattern": "gyroid", "enable_support": "0", "support_type": "tree(auto)", "support_style": "default",
        "filament_type": ["PLA", "PETG"], "brim_type": "auto_brim", "brim_width": "5", "seam_position": "back", "raft_first_layer_expansion": "-1",
        // None of these may reach the output.
        "outer_wall_speed": ["999"], "nozzle_temperature": ["299", "299"], "machine_start_gcode": "BAMBU_START", "default_acceleration": ["19999"],
    ]
    var bodies = "", build = "", config = "", plates = "", extra: [String: String] = [:]
    var parts: [String: String] = [:]
    var next = 1

    static func box(_ w: Double, _ d: Double, _ h: Double, paint: String = "") -> String {
        let v = [(0, 0, 0), (w, 0, 0), (w, d, 0), (0, d, 0), (0, 0, h), (w, 0, h), (w, d, h), (0, d, h)]
        let t = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)]
        return "<mesh><vertices>" + v.map { "<vertex x=\"\($0.0)\" y=\"\($0.1)\" z=\"\($0.2)\"/>" }.joined() + "</vertices><triangles>"
            + t.enumerated().map { "<triangle v1=\"\($1.0)\" v2=\"\($1.1)\" v3=\"\($1.2)\"\($0 == 4 ? " " + paint : "")/>" }.joined() + "</triangles></mesh>"
    }

    /// Adds an object whose parts live in a separate file, as Bambu Studio writes them.
    mutating func add(_ name: String, parts list: [(mesh: String, offset: String, type: String, settings: String)], at: [String], plate: Int?, settings: String = "") {
        let file = "3D/Objects/object_\(next).model", id = next * 100
        var body = "", comps = ""
        config += "<object id=\"\(id)\"><metadata key=\"name\" value=\"\(name)\"/>\(settings)"
        for (i, p) in list.enumerated() {
            body += "<object id=\"\(i + 1)\" type=\"model\">\(p.mesh)</object>"
            comps += "<component p:path=\"/\(file)\" objectid=\"\(i + 1)\" transform=\"1 0 0 0 1 0 0 0 1 \(p.offset)\"/>"
            config += "<part id=\"\(i + 1)\" subtype=\"\(p.type)\"><metadata key=\"name\" value=\"\(name) \(i + 1)\"/><metadata key=\"matrix\" value=\"1 0 0 0 0 1 0 0 0 0 1 0 0 0 0 1\"/>\(p.settings)<mesh_stat face_count=\"12\"/></part>"
        }
        config += "</object>"
        parts[file] = "<?xml version=\"1.0\"?><model unit=\"millimeter\"><resources>\(body)</resources><build/></model>"
        bodies += "<object id=\"\(id)\" type=\"model\"><components>\(comps)</components></object>"
        for (i, a) in at.enumerated() {
            build += "<item objectid=\"\(id)\" transform=\"1 0 0 0 1 0 0 0 1 \(a)\" printable=\"1\"/>"
            if let plate { extra["plate\(plate)", default: ""] += "<model_instance><metadata key=\"object_id\" value=\"\(id)\"/><metadata key=\"instance_id\" value=\"\(i)\"/></model_instance>" }
        }
        next += 1
    }

    func data(codes: String? = nil) -> Data {
        let w = ZipWriter()
        func add(_ n: String, _ s: String) { try! w.add(name: n, data: Data(s.utf8)) }
        add("3D/3dmodel.model", "<?xml version=\"1.0\"?><model unit=\"millimeter\" xmlns:p=\"x\"><metadata name=\"Title\">Test &amp; Box</metadata><metadata name=\"Application\">BambuStudio-02.05.00.66</metadata><resources>\(bodies)</resources><build>\(build)</build></model>")
        for (n, s) in parts { add(n, s) }
        if let settings { try! w.add(name: "Metadata/project_settings.config", data: JSONSerialization.data(withJSONObject: settings)) }
        let plates = extra.keys.filter { $0.hasPrefix("plate") }.sorted().map { "<plate><metadata key=\"plater_id\" value=\"\($0.dropFirst(5))\"/>\(extra[$0]!)</plate>" }.joined()
        if settings != nil { add("Metadata/model_settings.config", "<?xml version=\"1.0\"?><config>\(config)\(plates)</config>") }
        for (n, s) in extra where !n.hasPrefix("plate") { add(n, s) }
        return w.finish()
    }

    static func meta(_ k: String, _ v: String) -> String { "<metadata key=\"\(k)\" value=\"\(v)\"/>" }

    static var twoParts: Sample {
        var s = Sample()
        s.add("Stack", parts: [(box(30, 30, 10), "0 0 0", "normal_part", ""), (box(20, 20, 10), "5 5 10", "normal_part", meta("wall_loops", "6")),
                               (box(10, 10, 20), "0 0 0", "modifier_part", meta("sparse_infill_density", "60%"))], at: ["100 100 0"], plate: 1)
        return s
    }
    static var plates: Sample {
        var s = Sample()
        let paint = "paint_color=\"8\" paint_supports=\"4\" paint_seam=\"4\" paint_fuzzy_skin=\"4\""
        s.add("Painted", parts: [(box(20, 20, 20, paint: paint), "0 0 0", "normal_part", "")], at: ["10 10 0"], plate: 1, settings: meta("extruder", "1"))
        s.add("Second", parts: [(box(20, 20, 20), "0 0 0", "normal_part", "")], at: ["317.2 10 0"], plate: 2, settings: meta("extruder", "2") + meta("wall_loops", "7"))
        s.extra["Metadata/custom_gcode_per_layer.xml"] = "<custom_gcodes_per_layer><plate><plate_info id=\"1\"/><layer top_z=\"5.16\" type=\"2\" extruder=\"2\" color=\"#FF0000\" extra=\"\" gcode=\"tool_change\"/><layer top_z=\"9\" type=\"4\" extruder=\"1\" color=\"\" extra=\"M400\" gcode=\"M400\"/><mode value=\"MultiAsSingle\"/></plate></custom_gcodes_per_layer>"
        s.extra["Metadata/layer_heights_profile.txt"] = "object_id=1|0.000000;0.200000;0.200000;0.200000;10.000000;0.100000;20.000000;0.500000\n"
        s.extra["Metadata/layer_config_ranges.xml"] = "<objects><object id=\"2\"><range min_z=\"2\" max_z=\"8\"><option opt_key=\"wall_loops\">3</option><option opt_key=\"extruder\">0</option></range></object></objects>"
        return s
    }
    static var vase: Sample {
        var s = twoParts; s.settings!["spiral_mode"] = "1"
        s.parts = [:]; s.bodies = ""; s.build = ""; s.config = ""; s.extra = [:]
        s.add("Vase", parts: [(box(40, 40, 30), "0 0 0", "normal_part", "")], at: ["50 50 0"], plate: 1); return s
    }
    static var extremes: Sample {
        var s = twoParts
        for (k, v) in ["layer_height": "0.42", "initial_layer_print_height": "0.42", "sparse_infill_density": "100%", "enable_support": "1", "different_settings_to_system": ["wall_loops;tree_support_wall_count;outer_wall_speed", "", ""]] as [String: Any] { s.settings![k] = v }
        return s
    }
    static var bigPlate: Sample {
        var s = Sample()
        s.add("Tile", parts: [(box(110, 110, 5), "0 0 0", "normal_part", "")], at: ["5 5 0", "120 5 0", "5 125 0", "120 125 0"], plate: 1); return s
    }
    /// Painted, variable layer height and a color change, all on one plate.
    static var swap: Sample {
        var s = Sample(), p = plates
        s.add("Painted", parts: [(box(20, 20, 20, paint: "paint_color=\"8\" paint_seam=\"4\""), "0 0 0", "normal_part", "")], at: ["10 10 0"], plate: 1)
        for k in ["Metadata/custom_gcode_per_layer.xml", "Metadata/layer_heights_profile.txt"] { s.extra[k] = p.extra.removeValue(forKey: k) }
        return s
    }
    /// A T shape that cannot print without supports.
    static var overhang: Sample {
        var s = Sample(); s.settings!["enable_support"] = "1"; s.settings!["filament_type"] = ["PETG"]
        s.add("Tee", parts: [(box(10, 10, 20), "20 20 0", "normal_part", ""), (box(50, 50, 4), "0 0 20", "normal_part", "")], at: ["60 60 0"], plate: 1); return s
    }
    static var bare: Sample { var s = twoParts; s.settings = nil; return s }
}
