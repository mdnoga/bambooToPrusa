import Testing
@testable import BridgeCore

let limits = LayerLimits(min: 0.07, max: 0.3)

@Suite struct SettingsTests {
    func map(_ s: [String: String]) -> (values: [String: String], notes: [String]) { SettingsMapper.map(s, limits: limits) }

    @Test func translatesNamesAndValues() {
        let r = map(["layer_height": "0.16", "wall_loops": "4", "sparse_infill_density": "25%", "sparse_infill_pattern": "tri-hexagon",
                     "seam_position": "back", "enable_support": "1", "support_type": "tree(manual)", "ironing_type": "top",
                     "wall_sequence": "outer wall/inner wall", "top_surface_pattern": "monotonicline", "fuzzy_skin": "allwalls"])
        for (k, v) in ["layer_height": "0.16", "perimeters": "4", "fill_density": "25%", "fill_pattern": "stars", "seam_position": "rear",
                       "support_material": "1", "support_material_auto": "0", "support_material_style": "organic", "ironing": "1", "ironing_type": "top",
                       "external_perimeters_first": "1", "top_fill_pattern": "monotoniclines", "fuzzy_skin": "all"] { #expect(r.values[k] == v, "\(k)") }
        #expect(r.notes.isEmpty)
    }
    @Test func neverCopiesMachineTuning() {
        let r = map(["outer_wall_speed": "999", "nozzle_temperature": "299", "machine_start_gcode": "X", "default_acceleration": "20000",
                     "filament_flow_ratio": "2", "retraction_length": "9", "fan_max_speed": "1", "outer_wall_line_width": "0.9"])
        #expect(r.values.isEmpty)
    }
    @Test func clampsLayerHeight() {
        let r = map(["layer_height": "0.42"])
        #expect(r.values["layer_height"] == "0.3"); #expect(r.notes.count == 1)
    }
    @Test func solidInfillGetsAWorkingPattern() {
        #expect(map(["sparse_infill_density": "100%", "sparse_infill_pattern": "gyroid"]).values["fill_pattern"] == "rectilinear")
    }
    @Test func unknownPatternKeepsPrusaAndSaysSo() {
        let r = map(["sparse_infill_pattern": "crosshatch"])
        #expect(r.values["fill_pattern"] == nil); #expect(r.notes.count == 1)
    }
    @Test func vaseMode() {
        let v = map(["spiral_mode": "1", "wall_loops": "3", "enable_support": "1", "sparse_infill_density": "15%", "top_shell_layers": "5"]).values
        #expect(v["spiral_vase"] == "1"); #expect(v["perimeters"] == "1"); #expect(v["fill_density"] == "0%")
        #expect(v["top_solid_layers"] == "0"); #expect(v["support_material"] == "0")
    }
    @Test func autoBrimLeavesPrusaBrimAlone() {
        let v = map(["brim_type": "auto_brim", "brim_width": "5"]).values
        #expect(v["brim_width"] == nil); #expect(v["brim_type"] == nil)
    }
    @Test func automaticMinusOneIsNotCopied() {
        let v = map(["raft_first_layer_expansion": "-1", "support_interface_bottom_layers": "-1"]).values
        #expect(v["raft_first_layer_expansion"] == nil); #expect(v["support_material_bottom_interface_layers"] == "-1")
    }
    @Test func rejectedSettingsFallBackToPrusa() throws {
        var p = fakeProfiles(), notes: [String] = []
        p.validate = { $0.contains { $0 == ("perimeters", "9999") } ? "Error: Value out of range: perimeters" : nil }
        let c = try Converter.checkedConfig(base: [("perimeters", "2"), ("fill_density", "15%")], design: ["perimeters": "9999", "fill_density": "20%"], profiles: p) { notes.append($0) }
        #expect(c.map(\.1) == ["2", "20%"]); #expect(notes.count == 1)
        p.validate = { $0.contains { $0 == ("fill_density", "20%") } ? "Error: something vague" : nil }
        #expect(try Converter.checkedConfig(base: [("fill_density", "15%")], design: ["fill_density": "20%"], profiles: p) { _ in }.map(\.1) == ["15%"])
    }
    @Test func overridesHoldOnlyDifferences() {
        let global = ["wall_loops": "2", "support_type": "tree(auto)", "layer_height": "0.2"]
        let r = SettingsMapper.overrides(["wall_loops": "5", "extruder": "2", "outer_wall_speed": "9"], over: global, allowed: { _ in true }, limits: limits)
        #expect(r.values == ["perimeters": "5"])
    }
    @Test func choosesProfiles() {
        let p = fakeProfiles()
        #expect(p.choosePrint(layerHeight: 0.16).name == "0.15mm BALANCED @X")
        #expect(p.choosePrint(layerHeight: 0.2).name == "0.20mm BALANCED @X")
        #expect(p.choosePrint(layerHeight: nil).name == "0.20mm SPEED @X")
        #expect(p.chooseFilament(type: "PETG", from: filaments).name == "Generic PETG @X")
        #expect(p.chooseFilament(type: "PLA", from: filaments).name == "Generic PLA @X")
        let t = p.chooseFilament(type: "TPU", from: filaments)
        #expect(t.name == "Generic PLA @X"); #expect(t.note != nil)
    }
}

let filaments = ["Esun PETG @X", "Generic PETG @X", "Generic PLA @X"]
func fakeProfiles() -> PrusaProfiles {
    PrusaProfiles(printer: "X", selectedPrint: "0.20mm SPEED @X", selectedFilament: "Generic PLA @X",
        prints: ["0.15mm SPEED @X", "0.15mm BALANCED @X", "0.20mm SPEED @X", "0.20mm BALANCED @X"].map { PrintChoice(name: $0, filaments: filaments) },
        version: "2.9.8") { print, filament in
        [("bed_shape", "0x0,250x0,250x220,0x220"), ("filament_settings_id", filament), ("fill_density", "15%"), ("layer_height", "0.2"),
         ("max_layer_height", "0.3"), ("max_print_height", "270"), ("min_layer_height", "0.07"), ("nozzle_diameter", "0.4"), ("perimeters", "2"),
         ("print_settings_id", print), ("start_gcode", "PRUSA_START"), ("temperature", "225")]
    }
}
