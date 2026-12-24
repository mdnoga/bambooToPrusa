# MakerWorld to PrusaSlicer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Execution method: native, in this session. The folder is not a git repo, so there are no commit steps.

**Goal:** A Mac app that receives MakerWorld's "Open in Bambu Studio" link, converts the file and opens it in PrusaSlicer.

**Architecture:** A `BridgeCore` library does everything testable (link, zip, parse, map, write). A thin AppKit target `MakerWorldToPrusa` handles the link, download, messages and opening PrusaSlicer. A `bridge-cli` target runs the converter from a terminal for testing. Prusa values come from PrusaSlicer itself (`--save` with preset names), and design settings are laid on top.

**Tech Stack:** Swift 6.4 command line tools, Swift Package Manager, Swift Testing, AppKit, system zlib. No third-party code.

**Spec:** docs/superpowers/specs/2026-12-24-makerworld-to-prusa-design.md

## Global Constraints
- Never copy G-code, speeds, accelerations, temperatures, cooling, retraction or flow from the Bambu file.
- HTTPS only. Known hosts: `makerworld.com`, `bblmw.com` and their subdomains. Ask for any other host, including on redirect.
- Limits: 1 GB download, 4 GB unpacked in total. Reject XML with a DOCTYPE.
- Output: `~/Downloads/MakerWorld for Prusa/`, never overwriting.
- Installs to `~/Applications/MakerWorld to Prusa.app`. PrusaSlicer stays the default app for `.3mf`.

## Review Focus
1. Layer height above the nozzle's limit (designer used a 0.6 mm nozzle): clamp and report. (Task 2)
2. 100% infill with a pattern that cannot do 100%: use rectilinear so it still slices. (Task 2)
3. Multi-color file on a single-nozzle printer: slices in one color, says so. (Task 4)
4. A 3MF with no Bambu settings: convert shapes with the Prusa profile and say so. (Task 3)
5. Truncated or non-zip download, such as a sign-in page: clear error, nothing opened. (Task 1)

### Task 1: Input handling
**Files:** `Package.swift`, `Sources/BridgeCore/{BridgeLink,ZipArchive,XMLScanner}.swift`, `Tests/BridgeCoreTests/InputTests.swift`
**Produces:** `BridgeLink.parse(String) throws -> URL`; `BridgeLink.isTrusted(URL) -> Bool`; `ZipReader(data:)`, `.names`, `.read(String) throws -> Data?`; `ZipWriter.add(name:data:)`, `.finish() -> Data`; `XMLScanner.scan(Data, start:end:text:) throws`
- [ ] Tests first: encoded and `open?file=` links parse; `http`, `file` and empty links throw; `evilmakerworld.com` is untrusted; zip round trip; truncated zip and HTML throw; the size cap throws; entities decode; DOCTYPE throws.
- [ ] Implement; `swift test` passes.

### Task 2: Settings
**Files:** `Sources/BridgeCore/{SettingsMapper,PrusaProfiles}.swift`, `Tests/BridgeCoreTests/SettingsTests.swift`
**Produces:** `SettingsMapper.map([String:String], scope:, limits:) -> (values, notes)`; `PrusaProfiles.choosePrint`, `.chooseFilament`, `.baseConfig`
- [ ] Tests first: names and values translate (`tri-hexagon` to `stars`, `back` to `rear`, tree to `organic`); speeds, temperatures and G-code never appear; 0.42 mm clamps to the limit with a note; 100% gyroid becomes rectilinear; vase mode forces one wall, no top, no infill, no support; 0.16 mm picks `0.15mm BALANCED`; PETG picks Generic PETG; an unknown filament keeps the selected one with a note.
- [ ] Implement; `swift test` passes.

### Task 3: Read and convert the model
**Files:** `Sources/BridgeCore/{BambuProject,PrusaProjectWriter,Converter}.swift`, `Tests/BridgeCoreTests/ConvertTests.swift`
**Produces:** `Converter.convert(Data, profiles:) throws -> ConversionResult {data, notes, title}`
- [ ] Tests first: multi-file components are combined with transforms; triangle ranges are right for each part; part types map; all four paint kinds are kept; two plates land on beds 1 and 2, centered; an oversize plate is reported; height color changes become type 0; a file without settings converts with a note.
- [ ] Implement; `swift test` passes.

### Task 4: Check against the real PrusaSlicer
**Files:** `Sources/bridge-cli/main.swift`, `scripts/slice-check.sh`
- [ ] Convert generated samples, slice them with the installed PrusaSlicer in parallel, and compare the settings in the G-code: designer's walls, infill and supports, with Prusa's temperatures and start code.

### Task 5: The app
**Files:** `Sources/MakerWorldToPrusa/main.swift`, `scripts/install.sh`
- [ ] Handle links and dropped files, download with limits and host checks, show progress after 1 second, show notes or errors, then open PrusaSlicer.
- [ ] Install, then confirm the app owns `bambustudioopen` and `.3mf` still opens in its earlier default app.
- [ ] End-to-end: a dropped sample opens in PrusaSlicer, then one real MakerWorld click by Michael.
