import Foundation

/// Writes a project the way PrusaSlicer saves one: each object is a single mesh, and its
/// parts are triangle ranges listed in Slic3r_PE_model.config.
final class PrusaProjectWriter {
    private var model = Data(), config = "", vertices = Data(), triangles = Data()
    private var vertexCount = 0, triangleCount = 0, items = "", objectParts = ""
    private let version: String
    var layerProfiles: [String] = []
    var ranges: [Int: [(min: Double, max: Double, settings: [String: String])]] = [:]
    var heightCodes: [Int: [HeightCode]] = [:]
    var multiExtruder = false
    /// Stops while writing, not after. Repeated parts repeat their paint, names and settings,
    /// so a small file could otherwise fill the memory. ZIP files can't hold more than this anyway.
    var maxBytes = Int(UInt32.max)

    private func checkSize() throws {
        guard model.count + vertices.count + triangles.count + config.utf8.count + items.utf8.count < maxBytes else {
            throw BridgeError("This model is too large to convert.")
        }
    }

    init(version: String) { self.version = version.allSatisfy { $0.isLetter || $0.isNumber || ".-+".contains($0) } ? version : "2.9.0" }

    private func esc(_ s: String) -> String { XMLScanner.escape(s) }
    private func meta(_ type: String, _ key: String, _ value: String) -> String {
        "   <metadata type=\"\(type)\" key=\"\(esc(key))\" value=\"\(esc(value))\"/>\n"
    }
    private func settingsXML(_ type: String, _ s: [String: String]) -> String {
        s.sorted { $0.key < $1.key }.map { meta(type, $0.key, $0.value) }.joined()
    }

    func beginObject(id: Int, name: String, settings: [String: String]) {
        vertices = Data(); triangles = Data(); vertexCount = 0; triangleCount = 0
        model.append(Data("  <object id=\"\(id)\" type=\"model\">\n   <mesh>\n    <vertices>\n".utf8))
        config += " <object id=\"\(id)\" instances_count=\"1\">\n" + meta("object", "name", name) + settingsXML("object", settings)
    }

    func addPart(_ part: BambuPart, name: String, kind: String, settings: [String: String]) throws {
        let v = part.mesh.vertices, t = part.mesh.triangles
        // A mirrored transform turns triangles inside out; swapping two corners restores them.
        let flip = part.transform.mirrors
        var chunk = ""
        chunk.reserveCapacity(1 << 20)
        func flush(_ d: ReferenceWritableKeyPath<PrusaProjectWriter, Data>, force: Bool = false) throws {
            guard force || chunk.utf8.count > 1_000_000 else { return }
            self[keyPath: d].append(contentsOf: chunk.utf8)
            chunk.removeAll(keepingCapacity: true)
            try checkSize()
        }
        for i in stride(from: 0, to: v.count, by: 3) {
            let p = part.transform.apply(v[i], v[i + 1], v[i + 2])
            chunk += "<vertex x=\"\(Float(p.0))\" y=\"\(Float(p.1))\" z=\"\(Float(p.2))\"/>\n"
            try flush(\.vertices)
        }
        try flush(\.vertices, force: true)
        let base = Int32(vertexCount)
        for i in 0..<(t.count / 3) {
            let a = t[i * 3] + base, b = t[i * 3 + 1] + base, c = t[i * 3 + 2] + base
            chunk += "<triangle v1=\"\(a)\" v2=\"\(flip ? c : b)\" v3=\"\(flip ? b : c)\""
            if let paint = part.mesh.paint[i] { chunk += paint }
            chunk += "/>\n"
            try flush(\.triangles)
        }
        try flush(\.triangles, force: true)
        let count = t.count / 3
        config += "  <volume firstid=\"\(triangleCount)\" lastid=\"\(triangleCount + count - 1)\">\n" + meta("volume", "name", name)
        if kind == "ParameterModifier" { config += meta("volume", "modifier", "1") }
        config += meta("volume", "volume_type", kind) + settingsXML("volume", settings) + "  </volume>\n"
        vertexCount += v.count / 3
        triangleCount += count
        try checkSize()
    }

    func endObject() {
        model.append(vertices)
        model.append(Data("    </vertices>\n    <triangles>\n".utf8))
        model.append(triangles)
        model.append(Data("    </triangles>\n   </mesh>\n  </object>\n".utf8))
        config += " </object>\n"
        vertices = Data(); triangles = Data()
    }

    func addItem(object: Int, transform: Transform, printable: Bool) {
        items += "  <item objectid=\"\(object)\" transform=\"\(transform.text)\" printable=\"\(printable ? 1 : 0)\"/>\n"
    }

    func finish(title: String, config settings: [(String, String)]) throws -> Data {
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        var head = xml + "<model unit=\"millimeter\" xml:lang=\"en-US\" xmlns=\"http://schemas.microsoft.com/3dmanufacturing/core/2015/02\" xmlns:slic3rpe=\"http://schemas.slic3r.org/3mf/2017/06\">\n"
        for (k, v) in [("slic3rpe:Version3mf", "1"), ("slic3rpe:FdmSupportsPaintingVersion", "1"), ("slic3rpe:SeamPaintingVersion", "1"),
                       ("slic3rpe:MmPaintingVersion", "1"), ("Title", title), ("Application", "PrusaSlicer-\(version)")] {
            head += " <metadata name=\"\(k)\">\(esc(v))</metadata>\n"
        }
        var full = Data((head + " <resources>\n").utf8)
        full.append(model)
        full.append(Data((" </resources>\n <build>\n" + items + " </build>\n</model>\n").utf8))

        let zip = ZipWriter()
        func add(_ name: String, _ text: String) throws { try zip.add(name: name, data: Data(text.utf8)) }
        try add("[Content_Types].xml", xml + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"model\" ContentType=\"application/vnd.ms-package.3dmanufacturing-3dmodel+xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/></Types>")
        try add("_rels/.rels", xml + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Target=\"/3D/3dmodel.model\" Id=\"rel-1\" Type=\"http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel\"/></Relationships>")
        try zip.add(name: "3D/3dmodel.model", data: full)
        try add("Metadata/Slic3r_PE.config", "; generated by PrusaSlicer \(version)\n\n" + settings.map { "; \($0.0) = \($0.1)\n" }.joined())
        try add("Metadata/Slic3r_PE_model.config", xml + "<config>\n" + config + "</config>\n")
        if !layerProfiles.isEmpty { try add("Metadata/Slic3r_PE_layer_heights_profile.txt", layerProfiles.joined(separator: "\n") + "\n") }
        if !ranges.isEmpty {
            var s = xml + "<objects>\n"
            for (id, list) in ranges.sorted(by: { $0.key < $1.key }) {
                s += " <object id=\"\(id)\">\n"
                for r in list {
                    s += "  <range min_z=\"\(r.min)\" max_z=\"\(r.max)\">\n" + r.settings.sorted { $0.key < $1.key }.map { "   <option opt_key=\"\(esc($0.key))\">\(esc($0.value))</option>\n" }.joined() + "  </range>\n"
                }
                s += " </object>\n"
            }
            try add("Metadata/Prusa_Slicer_layer_config_ranges.xml", s + "</objects>\n")
        }
        if !heightCodes.isEmpty {
            var s = xml
            for (bed, codes) in heightCodes.sorted(by: { $0.key < $1.key }) {
                s += "<custom_gcodes_per_print_z bed_idx=\"\(bed)\">\n"
                for c in codes { s += " <code print_z=\"\(c.z)\" type=\"\(c.type)\" extruder=\"\(c.extruder)\" color=\"\(esc(c.color))\" extra=\"\(esc(c.extra))\"/>\n" }
                s += " <mode value=\"\(multiExtruder ? "MultiExtruder" : "SingleExtruder")\"/>\n</custom_gcodes_per_print_z>\n"
            }
            try add("Metadata/Prusa_Slicer_custom_gcode_per_print_z.xml", s)
        }
        return zip.finish()
    }
}
