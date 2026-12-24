import Foundation

/// 3MF transform: 12 numbers, row vectors, last three are the offset.
struct Transform: Equatable {
    var m: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]
    init() {}
    init(_ s: String?) throws {
        guard let s else { return }
        let v = s.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard v.count == 12, v.allSatisfy(\.isFinite) else { throw BridgeError("The model file contains damaged data.") }
        m = v
    }
    func apply(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double, Double) {
        (x * m[0] + y * m[3] + z * m[6] + m[9], x * m[1] + y * m[4] + z * m[7] + m[10], x * m[2] + y * m[5] + z * m[8] + m[11])
    }
    /// Self first, then `outer`.
    func then(_ o: Transform) -> Transform {
        var r = Transform()
        for row in 0..<4 {
            let a = m[row * 3], b = m[row * 3 + 1], c = m[row * 3 + 2]
            for col in 0..<3 { r.m[row * 3 + col] = a * o.m[col] + b * o.m[3 + col] + c * o.m[6 + col] + (row == 3 ? o.m[9 + col] : 0) }
        }
        return r
    }
    var mirrors: Bool {
        m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]) < 0
    }
    var text: String { m.map { SettingsMapper.isWhole($0) ? String(Int($0)) : String($0) }.joined(separator: " ") }
}

extension SettingsMapper { static func isWhole(_ d: Double) -> Bool { d == d.rounded() && abs(d) < 1e9 } }

final class Mesh {
    var vertices: [Double] = []
    var triangles: [Int32] = []
    /// PrusaSlicer paint attributes for the painted triangles only.
    var paint: [Int: String] = [:]
    var hasColorPaint = false
}

struct BambuPart { var mesh: Mesh, transform: Transform, id: Int }

struct BambuObject { var id: Int, name: String, parts: [BambuPart] }

struct BuildItem { var objectID: Int, transform: Transform, printable: Bool }

struct PartInfo { var id: Int, type = "normal_part", name = "", settings: [String: String] = [:] }
struct ObjectInfo { var name = "", settings: [String: String] = [:], parts: [PartInfo] = [] }
struct Plate { var id = 0, spiral: String?, instances: [(object: Int, instance: Int)] = [] }
struct HeightCode { var z: Double, type: Int, extruder: Int, color: String, extra: String }
struct HeightRange { var min: Double, max: Double, settings: [String: String] }

final class BambuProject {
    private(set) var objects: [BambuObject] = []
    private(set) var items: [BuildItem] = []
    private(set) var info: [Int: ObjectInfo] = [:]
    private(set) var plates: [Plate] = []
    private(set) var settings: [String: String] = [:]
    private(set) var lists: [String: [String]] = [:]
    private(set) var title = ""
    private(set) var heightCodes: [Int: [HeightCode]] = [:]
    /// Keyed by the object's 1-based position.
    private(set) var layerProfiles: [Int: [Double]] = [:]
    private(set) var ranges: [Int: [HeightRange]] = [:]

    private struct Raw { var mesh: Mesh?, components: [(path: String, id: Int, transform: Transform)] = [], name = "" }
    private let zip: ZipReader
    private var files: [String: [Int: Raw]] = [:]
    /// Totals for the whole project. Objects can repeat each other, so a tiny file can describe billions of parts.
    private var triangleCount = 0, vertexCount = 0, visits = 0

    init(_ data: Data) throws {
        zip = try ZipReader(data: data)
        let root = "3D/3dmodel.model"
        try load(root)
        var order: [Int] = []
        for i in items where !order.contains(i.objectID) { order.append(i.objectID) }
        for id in order {
            var parts: [BambuPart] = []
            try collect(path: root, id: id, transform: Transform(), depth: 0, into: &parts)
            if !parts.isEmpty { objects.append(BambuObject(id: id, name: files[root]?[id]?.name ?? "", parts: parts)) }
        }
        guard !objects.isEmpty else { throw BridgeError("This file has no 3D models in it. It may be a sliced, print-only file.") }
        if let d = try zip.read("Metadata/project_settings.config") { readSettings(d) }
        if let d = try zip.read("Metadata/model_settings.config") { try readModelSettings(d) }
        if let d = try zip.read("Metadata/custom_gcode_per_layer.xml") { try readHeightCodes(d) }
        if let d = try zip.read("Metadata/layer_heights_profile.txt") { readLayerProfiles(d) }
        if let d = try zip.read("Metadata/layer_config_ranges.xml") { try readRanges(d) }
        files = [:]
    }

    private func load(_ path: String) throws {
        guard files[path] == nil else { return }
        guard let data = try zip.read(path) else { throw BridgeError("The model file is missing some of its parts.") }
        let bad = BridgeError("The model file contains damaged data.")
        var result: [Int: Raw] = [:], id: Int?, raw = Raw(), scale = 1.0, metadata: String?
        let isRoot = files.isEmpty
        files[path] = [:]
        func scaled(_ t: Transform) -> Transform { var t = t; for i in 9..<12 { t.m[i] *= scale }; return t }
        try XMLScanner.scan(data, start: { tag in
            if tag.isNamed("vertex") {
                guard let x = tag.double("x"), let y = tag.double("y"), let z = tag.double("z"), let mesh = raw.mesh else { throw bad }
                mesh.vertices.append(x * scale); mesh.vertices.append(y * scale); mesh.vertices.append(z * scale)
            } else if tag.isNamed("triangle") {
                guard let a = tag.int("v1"), let b = tag.int("v2"), let c = tag.int("v3"), let mesh = raw.mesh else { throw bad }
                let n = mesh.vertices.count / 3
                guard a >= 0, b >= 0, c >= 0, a < n, b < n, c < n else { throw bad }
                mesh.triangles.append(Int32(a)); mesh.triangles.append(Int32(b)); mesh.triangles.append(Int32(c))
                var paint = ""
                func take(_ value: String?, _ name: String) {
                    if let value, !value.isEmpty, value.allSatisfy(\.isHexDigit) { paint += " slic3rpe:\(name)=\"\(value)\"" }
                }
                take(tag.attr("paint_supports") ?? tag.attr("slic3rpe:custom_supports"), "custom_supports")
                take(tag.attr("paint_seam") ?? tag.attr("slic3rpe:custom_seam"), "custom_seam")
                take(tag.attr("paint_fuzzy_skin") ?? tag.attr("slic3rpe:fuzzy_skin"), "fuzzy_skin")
                let before = paint.count
                take(tag.attr("paint_color") ?? tag.attr("slic3rpe:mmu_segmentation"), "mmu_segmentation")
                if paint.count > before { mesh.hasColorPaint = true }
                if !paint.isEmpty { mesh.paint[mesh.triangles.count / 3 - 1] = paint }
            } else if tag.isNamed("model") {
                switch tag.attr("unit") ?? "millimeter" {
                case "millimeter": scale = 1
                case "micron": scale = 0.001
                case "centimeter": scale = 10
                case "inch": scale = 25.4
                case "foot": scale = 304.8
                case "meter": scale = 1000
                default: throw bad
                }
            } else if tag.isNamed("object") {
                id = tag.int("id"); raw = Raw(); raw.name = tag.attr("name") ?? ""
            } else if tag.isNamed("mesh") {
                raw.mesh = Mesh()
            } else if tag.isNamed("component") {
                guard let ref = tag.int("objectid") else { throw bad }
                raw.components.append((ZipReader.normalize(tag.attr("p:path") ?? path), ref, scaled(try Transform(tag.attr("transform")))))
            } else if tag.isNamed("item"), isRoot {
                guard let ref = tag.int("objectid") else { throw bad }
                items.append(BuildItem(objectID: ref, transform: scaled(try Transform(tag.attr("transform"))), printable: tag.attr("printable") != "0"))
            } else if tag.isNamed("metadata") {
                metadata = tag.attr("name")
            }
        }, end: { name in
            if name == "object", let i = id { result[i] = raw; id = nil }
            if name == "metadata" { metadata = nil }
        }, text: { text in
            if isRoot, metadata == "Title" { self.title += text }
        })
        files[path] = result
    }

    private func collect(path: String, id: Int, transform: Transform, depth: Int, into parts: inout [BambuPart]) throws {
        guard depth < 10 else { throw BridgeError("The model file is nested too deeply.") }
        let tooLarge = BridgeError("This model is too large to convert.")
        visits += 1
        guard visits <= 40_000 else { throw tooLarge }
        try load(path)
        guard let raw = files[path]?[id] else { throw BridgeError("The model file is missing some of its parts.") }
        if let mesh = raw.mesh, !mesh.triangles.isEmpty {
            triangleCount += mesh.triangles.count / 3
            vertexCount += mesh.vertices.count / 3
            guard triangleCount < 60_000_000, vertexCount < 60_000_000 else { throw tooLarge }
            parts.append(BambuPart(mesh: mesh, transform: transform, id: id))
        }
        for c in raw.components {
            var nested: [BambuPart] = []
            try collect(path: c.path, id: c.id, transform: c.transform.then(transform), depth: depth + 1, into: &nested)
            // Settings refer to the component directly under the object.
            for var p in nested { if depth == 0 { p.id = c.id }; parts.append(p) }
        }
    }

    private func readSettings(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        for (k, v) in root {
            if let s = v as? String { settings[k] = s }
            else if let a = v as? [String] { lists[k] = a; if let f = a.first { settings[k] = f } }
        }
    }

    private func readModelSettings(_ data: Data) throws {
        var object: Int?, current = ObjectInfo(), part: PartInfo?, plate: Plate?, instance: (Int?, Int?)?
        try XMLScanner.scan(data, start: { tag in
            switch tag.name {
            case "object": object = tag.int("id"); current = ObjectInfo()
            case "part": part = PartInfo(id: tag.int("id") ?? -1, type: tag.attr("subtype") ?? "normal_part")
            case "plate": plate = Plate()
            case "model_instance": instance = (nil, nil)
            case "metadata":
                guard let key = tag.attr("key"), let value = tag.attr("value") else { return }
                if instance != nil {
                    if key == "object_id" { instance!.0 = Int(value) } else if key == "instance_id" { instance!.1 = Int(value) }
                } else if plate != nil {
                    if key == "plater_id" { plate!.id = Int(value) ?? 0 } else if key == "spiral_mode" { plate!.spiral = value }
                } else if part != nil {
                    if key == "name" { part!.name = value } else { part!.settings[key] = value }
                } else if object != nil {
                    if key == "name" { current.name = value } else { current.settings[key] = value }
                }
            default: break
            }
        }, end: { name in
            switch name {
            case "part": if let p = part { current.parts.append(p) }; part = nil
            case "object": if let o = object { info[o] = current }; object = nil
            case "model_instance": if let i = instance, let o = i.0 { plate?.instances.append((o, i.1 ?? 0)) }; instance = nil
            case "plate": if let p = plate { plates.append(p) }; plate = nil
            default: break
            }
        })
    }

    private func readHeightCodes(_ data: Data) throws {
        var plate = 1
        try XMLScanner.scan(data, start: { tag in
            if tag.isNamed("plate") { plate = 1 }
            if tag.isNamed("plate_info") { plate = tag.int("id") ?? 1 }
            if tag.isNamed("layer"), let z = tag.double("top_z") {
                let legacy = tag.attr("gcode") == "tool_change" ? 2 : 4
                heightCodes[plate, default: []].append(HeightCode(z: z, type: tag.int("type") ?? legacy, extruder: tag.int("extruder") ?? 1,
                    color: tag.attr("color") ?? "", extra: tag.attr("extra") ?? ""))
            }
        })
    }

    private func readLayerProfiles(_ data: Data) {
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let halves = line.split(separator: "|")
            guard halves.count == 2, let id = halves[0].split(separator: "=").last.flatMap({ Int($0) }) else { continue }
            let values = halves[1].split(separator: ";").compactMap { Double($0) }
            if values.count > 4, values.count % 2 == 0 { layerProfiles[id] = values }
        }
    }

    private func readRanges(_ data: Data) throws {
        var object = 0, range: HeightRange?, key: String?, value = ""
        try XMLScanner.scan(data, start: { tag in
            if tag.isNamed("object") { object = tag.int("id") ?? 0 }
            if tag.isNamed("range"), let a = tag.double("min_z"), let b = tag.double("max_z") { range = HeightRange(min: a, max: b, settings: [:]) }
            if tag.isNamed("option") { key = tag.attr("opt_key"); value = "" }
        }, end: { name in
            if name == "option", let k = key { range?.settings[k] = value; key = nil }
            if name == "range", let r = range { ranges[object, default: []].append(r); range = nil }
        }, text: { if key != nil { value += $0 } })
    }
}
