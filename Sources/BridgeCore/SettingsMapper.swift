import Foundation

public struct LayerLimits {
    public var min: Double, max: Double
    public init(min: Double, max: Double) { self.min = min; self.max = max }
}

/// Translates Bambu design settings to PrusaSlicer names and values.
/// Only listed settings are ever copied, so machine tuning cannot leak through.
public enum SettingsMapper {
    public typealias Values = [String: String]

    /// Same meaning and value in both slicers.
    static let direct: [String: String] = [
        "wall_loops": "perimeters", "top_shell_layers": "top_solid_layers", "bottom_shell_layers": "bottom_solid_layers",
        "top_shell_thickness": "top_solid_min_thickness", "bottom_shell_thickness": "bottom_solid_min_thickness",
        "infill_direction": "fill_angle", "infill_combination": "automatic_infill_combination",
        "support_threshold_angle": "support_material_threshold", "support_on_build_plate_only": "support_material_buildplate_only",
        "support_top_z_distance": "support_material_contact_distance", "support_bottom_z_distance": "support_material_bottom_contact_distance",
        "support_object_xy_distance": "support_material_xy_spacing", "support_interface_top_layers": "support_material_interface_layers",
        "support_interface_bottom_layers": "support_material_bottom_interface_layers",
        "support_interface_spacing": "support_material_interface_spacing", "support_base_pattern_spacing": "support_material_spacing",
        "enforce_support_layers": "support_material_enforce_layers", "bridge_no_support": "dont_support_bridges",
        "raft_layers": "raft_layers", "raft_contact_distance": "raft_contact_distance", "raft_expansion": "raft_expansion",
        "raft_first_layer_density": "raft_first_layer_density", "raft_first_layer_expansion": "raft_first_layer_expansion",
        "fuzzy_skin_thickness": "fuzzy_skin_thickness", "fuzzy_skin_point_distance": "fuzzy_skin_point_dist",
        "detect_thin_wall": "thin_walls", "wall_generator": "perimeter_generator", "interface_shells": "interface_shells",
        "reduce_crossing_wall": "avoid_crossing_perimeters", "bridge_angle": "bridge_angle",
    ]
    static let translated: Set<String> = [
        "layer_height", "initial_layer_print_height", "sparse_infill_density", "sparse_infill_pattern", "top_surface_pattern",
        "bottom_surface_pattern", "enable_support", "support_type", "support_style", "support_base_pattern", "support_interface_pattern",
        "brim_type", "brim_width", "brim_object_gap", "seam_position", "ironing_type", "fuzzy_skin", "spiral_mode", "wall_sequence",
        "wall_infill_order", "top_one_wall_type", "xy_hole_compensation", "xy_contour_compensation", "ensure_vertical_shell_thickness",
        "print_sequence",
    ]
    /// Deliberately left to the Prusa profile, so not worth reporting.
    static let tuning = ["speed", "accel", "jerk", "temp", "fan", "flow", "gcode", "line_width", "retract", "cool", "filament",
                         "prime", "flush", "wipe", "timelapse", "compatible", "inherits", "resolution", "elefant", "purge", "skirt"]

    static let infill = ["zig-zag": "rectilinear", "rectilinear": "rectilinear", "tri-hexagon": "stars", "monotonicline": "monotoniclines",
                         "globalmonotonicline": "monotoniclines"]
    static let sameInfill: Set = ["concentric", "grid", "line", "cubic", "triangles", "gyroid", "honeycomb", "adaptivecubic", "monotonic",
                                  "alignedrectilinear", "3dhoneycomb", "hilbertcurve", "archimedeanchords", "octagramspiral",
                                  "supportcubic", "lightning", "zigzag"]
    static let solidInfill: Set = ["rectilinear", "monotonic", "monotoniclines", "alignedrectilinear", "concentric", "hilbertcurve",
                                   "archimedeanchords", "octagramspiral"]

    /// Settings PrusaSlicer accepts on a part or height range.
    static let partKeys: Set = ["perimeters", "top_solid_layers", "bottom_solid_layers", "top_solid_min_thickness",
        "bottom_solid_min_thickness", "fill_angle", "automatic_infill_combination", "fuzzy_skin", "fuzzy_skin_thickness",
        "fuzzy_skin_point_dist", "thin_walls", "bridge_angle", "fill_density", "fill_pattern", "top_fill_pattern", "bottom_fill_pattern",
        "ironing", "ironing_type", "external_perimeters_first", "top_one_perimeter_type", "ensure_vertical_shell_thickness"]
    /// Settings PrusaSlicer only accepts for the whole print.
    static let printOnly: Set = ["first_layer_height", "spiral_vase", "avoid_crossing_perimeters"]

    public static func isKnown(_ key: String) -> Bool {
        direct[key] != nil || translated.contains(key) || tuning.contains { key.contains($0) }
    }

    public static func map(_ s: Values, limits: LayerLimits) -> (values: Values, notes: [String]) {
        var v: Values = [:], notes: [String] = []
        func pretty(_ key: String) -> String { key.replacingOccurrences(of: "_", with: " ") }

        for (from, to) in direct {
            // Guards against list values and "nil" placeholders.
            guard let x = s[from], isSimple(x) else { continue }
            // Bambu uses -1 for "automatic", which PrusaSlicer rejects nearly everywhere.
            if x.hasPrefix("-"), !(from == "support_interface_bottom_layers" && x == "-1") { continue }
            v[to] = x
        }
        for (from, to, label) in [("layer_height", "layer_height", "Layer height"), ("initial_layer_print_height", "first_layer_height", "First layer height")] {
            guard let raw = s[from], let h = Double(raw), h > 0 else { continue }
            let c = Swift.min(Swift.max(h, limits.min), limits.max)
            v[to] = number(c)
            if c != h { notes.append("\(label) changed from \(number(h)) to \(number(c)) mm to suit your nozzle.") }
        }

        func pattern(_ from: String, _ to: String, solid: Bool) {
            guard let raw = s[from] else { return }
            if let p = infill[raw] ?? (sameInfill.contains(raw) ? raw : nil), !solid || solidInfill.contains(p) { v[to] = p }
            else { notes.append("\(pretty(from).capitalizedFirst) \"\(raw)\" isn't in PrusaSlicer, so your Prusa profile's pattern is used.") }
        }
        pattern("sparse_infill_pattern", "fill_pattern", solid: false)
        pattern("top_surface_pattern", "top_fill_pattern", solid: true)
        pattern("bottom_surface_pattern", "bottom_fill_pattern", solid: true)
        if let raw = s["sparse_infill_density"], let d = Double(raw.replacingOccurrences(of: "%", with: "")), (0...100).contains(d) {
            v["fill_density"] = number(d) + "%"
            if d == 100, !solidInfill.contains(v["fill_pattern"] ?? "") { v["fill_pattern"] = "rectilinear" }
        }

        if let on = s["enable_support"] { v["support_material"] = on == "1" ? "1" : "0" }
        if let type = s["support_type"] { v["support_material_auto"] = type.contains("manual") ? "0" : "1" }
        if s["support_type"] != nil || s["support_style"] != nil {
            let style = s["support_style"] ?? "default"
            if s["support_type"]?.hasPrefix("tree") ?? style.hasPrefix("tree") { v["support_material_style"] = "organic" }
            else { v["support_material_style"] = style == "snug" ? "snug" : "grid" }
        }
        if let p = s["support_base_pattern"], ["rectilinear", "rectilinear-grid", "honeycomb"].contains(p) { v["support_material_pattern"] = p }
        if let p = s["support_interface_pattern"], ["auto", "rectilinear", "concentric"].contains(p) { v["support_material_interface_pattern"] = p }

        switch s["brim_type"] {
        case "no_brim": v["brim_type"] = "no_brim"; v["brim_width"] = "0"
        case let t? where ["outer_only", "inner_only", "outer_and_inner"].contains(t):
            v["brim_type"] = t
            if let w = s["brim_width"], isSimple(w) { v["brim_width"] = w }
            if let g = s["brim_object_gap"], isSimple(g) { v["brim_separation"] = g }
        case "brim_ears", "painted": notes.append("Brim ears aren't carried over. Add a brim in PrusaSlicer if corners might lift.")
        default: break // "auto_brim" is Bambu's automatic default; the Prusa profile decides.
        }

        if let p = s["seam_position"], let q = ["nearest": "nearest", "aligned": "aligned", "back": "rear", "random": "random"][p] { v["seam_position"] = q }
        if let t = s["ironing_type"] {
            if let q = ["top": "top", "topmost": "topmost", "solid": "solid"][t] { v["ironing"] = "1"; v["ironing_type"] = q } else { v["ironing"] = "0" }
        }
        if let f = s["fuzzy_skin"], let q = ["none": "none", "disabled_fuzzy": "none", "external": "external", "all": "all", "allwalls": "all"][f] { v["fuzzy_skin"] = q }
        if let o = s["wall_sequence"] ?? s["wall_infill_order"] {
            if o.hasPrefix("outer wall") || o == "infill/outer wall/inner wall" { v["external_perimeters_first"] = "1" }
            else {
                v["external_perimeters_first"] = "0"
                if o.hasPrefix("inner-outer-inner") { notes.append("Inner-outer-inner wall order isn't in PrusaSlicer, so inner walls print first.") }
            }
        }
        if let t = s["top_one_wall_type"], let q = ["not apply": "none", "all top": "top", "topmost": "topmost"][t] { v["top_one_perimeter_type"] = q }
        if let e = s["ensure_vertical_shell_thickness"], let q = ["enabled": "enabled", "partial": "partial", "disabled": "disabled", "1": "enabled", "0": "partial"][e] {
            v["ensure_vertical_shell_thickness"] = q
        }
        let hole = Double(s["xy_hole_compensation"] ?? "") ?? 0, contour = Double(s["xy_contour_compensation"] ?? "") ?? 0
        if hole != 0 || contour != 0 {
            // Bambu grows holes with positive values; PrusaSlicer has one value that grows the solid.
            if hole == -contour { v["xy_size_compensation"] = number(contour) }
            else { notes.append("Separate hole and outline size corrections (\(number(hole)) / \(number(contour)) mm) aren't in PrusaSlicer. Check tight fits.") }
        }
        if s["print_sequence"] == "by object" { notes.append("The designer printed objects one at a time. This project prints them together, which is safer for your printer's clearances.") }
        if let m = s["spiral_mode"] {
            v["spiral_vase"] = m == "1" ? "1" : "0"
            if m == "1" {
                for (k, x) in ["perimeters": "1", "top_solid_layers": "0", "fill_density": "0%", "support_material": "0", "thin_walls": "0",
                               "top_solid_min_thickness": "0", "ensure_vertical_shell_thickness": "enabled"] { v[k] = x }
            }
        }
        return (v, notes)
    }

    /// Settings an object, part or height range changes, compared with what it inherits.
    public static func overrides(_ own: Values, over parent: Values, allowed: (String) -> Bool, limits: LayerLimits) -> (values: Values, notes: [String]) {
        guard !own.isEmpty else { return ([:], []) }
        let before = map(parent, limits: limits), after = map(parent.merging(own) { $1 }, limits: limits)
        return (after.values.filter { before.values[$0.key] != $0.value && allowed($0.key) }, after.notes.filter { !before.notes.contains($0) })
    }

    static func isSimple(_ s: String) -> Bool {
        !s.isEmpty && s != "nil" && s.count < 40 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._%-+".contains($0)) }
    }

    static func number(_ d: Double) -> String {
        let r = (d * 100_000).rounded() / 100_000
        return r == r.rounded() && abs(r) < 1e9 ? String(Int(r)) : String(r)
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
