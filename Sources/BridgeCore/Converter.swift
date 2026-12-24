import Foundation

public struct ConversionResult {
    public let data: Data
    /// Things the user should know, in plain words. Empty when everything carried over.
    public let notes: [String]
    public let title: String
}

public enum Converter {
    public static func convert(_ input: Data, profiles: PrusaProfiles) throws -> ConversionResult {
        let project = try BambuProject(input)
        var notes: [String] = []
        func note(_ s: String) { if !notes.contains(s) { notes.append(s) } }
        func info(_ o: BambuObject) -> ObjectInfo { project.info[o.id] ?? ObjectInfo() }

        // Presets: Prusa supplies every value, design settings go on top.
        var globals = project.settings
        if project.plates.filter({ !$0.instances.isEmpty }).count == 1, let s = project.plates.first(where: { !$0.instances.isEmpty })?.spiral { globals["spiral_mode"] = s }
        else if project.plates.contains(where: { $0.spiral == "1" }), globals["spiral_mode"] != "1" { note("Some plates used vase mode. PrusaSlicer sets that for the whole project, so turn on Spiral vase yourself for those.") }
        if project.settings.isEmpty { note("This file has no print settings, so your Prusa profile's settings are used.") }
        let choice = profiles.choosePrint(layerHeight: globals["layer_height"].flatMap(Double.init))
        func extruder(_ s: [String: String]) -> Int? { s["extruder"].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil } }
        let first = project.objects[0]
        let mainExtruder = extruder(partInfo(first, info(first), 0).settings) ?? extruder(info(first).settings) ?? 1
        let types = project.lists["filament_type"] ?? []
        let type = types.indices.contains(mainExtruder - 1) ? types[mainExtruder - 1] : types.first
        let filament = profiles.chooseFilament(type: type, from: choice.filaments)
        filament.note.map(note)

        // Saved projects get shared, so leave out the printer's address and login, as PrusaSlicer does.
        let base = try profiles.resolve(choice.name, filament.name).filter { $0.0 != "print_host" && !$0.0.hasPrefix("printhost_") }
        let baseValues = Dictionary(base, uniquingKeysWith: { $1 })
        func firstNumber(_ key: String) -> Double? { baseValues[key]?.split(separator: ",").first.flatMap { Double($0) } }
        let nozzle = firstNumber("nozzle_diameter") ?? 0.4
        let limits = LayerLimits(min: firstNumber("min_layer_height").flatMap { $0 > 0 ? $0 : nil } ?? 0.05,
                                 max: firstNumber("max_layer_height").flatMap { $0 > 0 ? $0 : nil } ?? nozzle * 0.75)
        let multiExtruder = (baseValues["nozzle_diameter"] ?? "").split(separator: ",").count > 1
        let mapped = SettingsMapper.map(globals, limits: limits)
        mapped.notes.forEach(note)

        // Bambu records which settings the designer changed. Report any we don't translate.
        let changed = (project.lists["different_settings_to_system"]?.first ?? "").split(separator: ";").map(String.init)
        let lost = changed.filter { !$0.isEmpty && !SettingsMapper.isKnown($0) }.map { $0.replacingOccurrences(of: "_", with: " ") }
        if !lost.isEmpty { note("The designer also changed settings that aren't carried over: \(lost.sorted().joined(separator: ", ")).") }

        // Geometry and per-part settings.
        let writer = PrusaProjectWriter(version: profiles.version)
        var usedExtruders = Set<Int>(), painted = false, boxes: [Int: (parts: [BambuPart], solid: [Bool])] = [:]
        for (index, object) in project.objects.enumerated() {
            let oi = info(object)
            let objectMap = SettingsMapper.overrides(oi.settings, over: globals, allowed: { !SettingsMapper.printOnly.contains($0) }, limits: limits)
            objectMap.notes.forEach(note)
            var objectValues = objectMap.values
            if multiExtruder, let e = extruder(oi.settings) { objectValues["extruder"] = String(e) }
            let inherited = globals.merging(oi.settings) { $1 }
            let name = [oi.name, object.name, project.title].first { !$0.isEmpty } ?? "Object \(index + 1)"
            writer.beginObject(id: index + 1, name: name, settings: objectValues)
            var solid: [Bool] = []
            for (i, part) in object.parts.enumerated() {
                let pi = partInfo(object, oi, i)
                let kind = ["negative_part": "NegativeVolume", "modifier_part": "ParameterModifier", "support_enforcer": "SupportEnforcer",
                            "support_blocker": "SupportBlocker"][pi.type] ?? "ModelPart"
                solid.append(kind == "ModelPart")
                let partMap = SettingsMapper.overrides(pi.settings, over: inherited, allowed: SettingsMapper.partKeys.contains, limits: limits)
                partMap.notes.forEach(note)
                var values = partMap.values
                if multiExtruder, let e = extruder(pi.settings) { values["extruder"] = String(e) }
                if kind == "ModelPart" { usedExtruders.insert(extruder(pi.settings) ?? extruder(oi.settings) ?? 1); painted = painted || part.mesh.hasColorPaint }
                else if kind == "ParameterModifier", let e = extruder(pi.settings) { usedExtruders.insert(e) }
                if part.transform.mirrors, !part.mesh.paint.isEmpty { note("\"\(name)\" has paint on a mirrored part. Check the paint in PrusaSlicer.") }
                try writer.addPart(part, name: pi.name.isEmpty ? name : pi.name, kind: kind, settings: values)
            }
            writer.endObject()
            boxes[object.id] = (object.parts, solid)
        }
        if !multiExtruder, painted || usedExtruders.count > 1 {
            note("This model uses more than one color. Your printer is set up for a single filament, so it will print in one color.")
        }

        // Plates become beds.
        let layout = try BedLayout(bedShape: baseValues["bed_shape"] ?? "")
        let indexOf = Dictionary(uniqueKeysWithValues: project.objects.enumerated().map { ($1.id, $0 + 1) })
        var seen: [Int: Int] = [:], groups: [Int: [BuildItem]] = [:], unplated: [BuildItem] = []
        let hasPlates = project.plates.contains { !$0.instances.isEmpty }
        for item in project.items where indexOf[item.objectID] != nil {
            let instance = seen[item.objectID, default: 0]
            seen[item.objectID] = instance + 1
            if let p = project.plates.first(where: { $0.instances.contains { $0.object == item.objectID && $0.instance == instance } }) { groups[p.id, default: []].append(item) }
            else if hasPlates { unplated.append(item) } else { groups[1, default: []].append(item) }
        }
        var ordered: [(plate: Int?, items: [BuildItem])] = groups.keys.sorted().map { ($0, groups[$0]!) }
        if !unplated.isEmpty { ordered.append((nil, unplated)); note("Some objects weren't on any of the designer's plates. They're on the last bed.") }

        let maxHeight = firstNumber("max_print_height") ?? .infinity
        var bed = 0, skipped = 0, bedOfPlate: [Int: Int] = [:]
        for group in ordered {
            let itemBoxes = group.items.map { item in
                var b = Box()
                let (parts, solid) = boxes[item.objectID]!
                for (part, isSolid) in zip(parts, solid) where isSolid || !solid.contains(true) {
                    let t = part.transform.then(item.transform), v = part.mesh.vertices
                    for i in stride(from: 0, to: v.count, by: 3) { let p = t.apply(v[i], v[i + 1], v[i + 2]); b.add(p.0, p.1, p.2) }
                }
                return b
            }
            for (item, b) in zip(group.items, itemBoxes) where !layout.fits(b) || b.maxZ > maxHeight {
                let name = info(project.objects[indexOf[item.objectID]! - 1]).name
                note("\"\(name.isEmpty ? "An object" : name)\" is \(Int(b.width.rounded(.up))) x \(Int(b.depth.rounded(.up))) x \(Int(b.maxZ.rounded(.up))) mm, which may be too large for your printer. Try rotating or scaling it.")
            }
            let placed = layout.place(itemBoxes)
            if placed.rearranged { note("A plate was laid out for a larger bed, so its parts were rearranged to fit yours.") }
            if let p = group.plate { bedOfPlate[p] = bed }
            for (item, move) in zip(group.items, placed.moves) {
                let target = bed + move.bed
                guard target < BedLayout.maxBeds else { skipped += 1; continue }
                let o = layout.offset(bed: target)
                var t = item.transform
                t.m[9] += move.dx + o.0; t.m[10] += move.dy + o.1
                writer.addItem(object: indexOf[item.objectID]!, transform: t, printable: item.printable)
            }
            bed += (placed.moves.map(\.bed).max() ?? 0) + 1
        }
        if skipped > 0 { note("PrusaSlicer allows \(BedLayout.maxBeds) beds per project, so \(skipped) object\(skipped == 1 ? " was" : "s were") left out.") }

        writeHeightData(project, writer: writer, limits: limits, globals: globals, bedOfPlate: bedOfPlate, multiExtruder: multiExtruder,
                        baseLayerHeight: baseValues["layer_height"] ?? "0.2",
                        info: info, note: note)

        let config = try checkedConfig(base: base, design: mapped.values, profiles: profiles, note: note)
        return ConversionResult(data: try writer.finish(title: project.title, config: config), notes: notes, title: project.title)
    }

    /// Lays design settings over the Prusa profile, then has PrusaSlicer check the result.
    /// A design setting it rejects goes back to the Prusa value.
    static func checkedConfig(base: [(String, String)], design: [String: String], profiles: PrusaProfiles, note: (String) -> Void) throws -> [(String, String)] {
        var design = design
        let present = Set(base.map(\.0))
        func merged() -> [(String, String)] {
            base.map { ($0.0, design[$0.0] ?? $0.1) } + design.filter { !present.contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        }
        for _ in 0..<12 {
            guard let complaint = try profiles.validate(merged()) else { return merged() }
            let words = Set(complaint.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
            guard let bad = design.keys.first(where: words.contains) else { break }
            design[bad] = nil
            note("PrusaSlicer didn't accept the designer's \"\(bad.replacingOccurrences(of: "_", with: " "))\" setting, so your Prusa profile's value is used.")
        }
        note("PrusaSlicer didn't accept the designer's print settings together, so your Prusa profile's settings are used. Set walls, infill and supports yourself.")
        return base
    }

    private static func partInfo(_ object: BambuObject, _ info: ObjectInfo, _ i: Int) -> PartInfo {
        let id = object.parts[i].id
        if info.parts.count == object.parts.count, info.parts[i].id == id { return info.parts[i] }
        return info.parts.first { $0.id == id } ?? (info.parts.count == object.parts.count ? info.parts[i] : PartInfo(id: id))
    }

    private static func writeHeightData(_ project: BambuProject, writer: PrusaProjectWriter, limits: LayerLimits, globals: [String: String],
                                        bedOfPlate: [Int: Int], multiExtruder: Bool, baseLayerHeight: String, info: (BambuObject) -> ObjectInfo, note: (String) -> Void) {
        for (position, profile) in project.layerProfiles.sorted(by: { $0.key < $1.key }) {
            var p = profile
            for i in stride(from: 1, to: p.count, by: 2) { p[i] = min(max(p[i], limits.min), limits.max) }
            writer.layerProfiles.append("object_id=\(position)|" + p.map { String($0) }.joined(separator: ";"))
        }
        for (position, ranges) in project.ranges.sorted(by: { $0.key < $1.key }) where project.objects.indices.contains(position - 1) {
            let parent = globals.merging(info(project.objects[position - 1]).settings) { $1 }
            for r in ranges {
                let m = SettingsMapper.overrides(r.settings, over: parent, allowed: { SettingsMapper.partKeys.contains($0) || $0 == "layer_height" }, limits: limits)
                m.notes.forEach(note)
                var values = m.values
                // Both are required. Without an extruder, PrusaSlicer 2.9 shows an empty "Layers"
                // entry and then hangs forever when the project is closed.
                values["layer_height"] = values["layer_height"] ?? SettingsMapper.map(parent, limits: limits).values["layer_height"] ?? baseLayerHeight
                values["extruder"] = multiExtruder ? r.settings["extruder"].flatMap { Int($0) }.map(String.init) ?? "0" : "0"
                writer.ranges[position, default: []].append((r.min, r.max, values))
            }
        }
        var dropped = false, swaps = false
        for (plate, codes) in project.heightCodes.sorted(by: { $0.key < $1.key }) {
            guard let bed = bedOfPlate[plate] ?? (bedOfPlate.isEmpty ? 0 : nil), bed < BedLayout.maxBeds else { continue }
            for c in codes.sorted(by: { $0.z < $1.z }) {
                switch c.type {
                case 0, 2:
                    let toSwap = c.type == 0 || !multiExtruder
                    swaps = swaps || toSwap
                    writer.heightCodes[bed, default: []].append(HeightCode(z: c.z, type: toSwap ? 0 : 2, extruder: multiExtruder ? c.extruder : 1, color: c.color, extra: ""))
                case 1: writer.heightCodes[bed, default: []].append(HeightCode(z: c.z, type: 1, extruder: 1, color: "", extra: c.extra))
                default: dropped = true
                }
            }
        }
        writer.multiExtruder = multiExtruder
        if swaps { note("Color changes at set heights are included. The printer will pause for you to swap filament.") }
        if dropped { note("Custom G-code at certain heights was removed because it was written for a Bambu printer.") }
    }
}
