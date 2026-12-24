# MakerWorld to PrusaSlicer: short design

Status: approved 2026-12-24. Follow-ups are in TODO.md at the project root.

## Intent
Clicking "Open in Bambu Studio" on MakerWorld should open the model in PrusaSlicer, ready for a Prusa CORE One, with no manual downloading or repair.

## Decided by Michael
- The app takes over "Open in Bambu Studio" and opens the result in PrusaSlicer.
- Keep layer height, walls, infill, supports and paint.
- Speeds and temperatures come from Prusa profiles.

## Goals
- One click from MakerWorld to a sliceable PrusaSlicer project.
- Say plainly when something could not be carried over.

## Non-goals
- Sending prints to the printer, slicing automatically, or browsing MakerWorld.
- Windows or Linux. Working around MakerWorld sign-in or download limits.

## What would make it a failure
- Bambu G-code, speeds or temperatures reaching the CORE One.
- Silently dropping settings or parts.

## Approaches
1. **Native Mac app with its own converter (chosen by Claude).** Swift, no extra installs. Most work, but keeps the settings.
2. **Link catcher only.** Downloads the file and passes it to PrusaSlicer unchanged. Very small, but loses the print settings, so it misses the goal.
3. **Wrap the community `3mf_bambu2prusa` Python tool.** Saves some work, but adds a Python dependency and GPL-3.0 terms, and its handling of settings is unverified.

## Facts checked
- Bambu Studio's Mac link is `bambustudioopen://` followed by a percent-encoded download URL (BambuStudio source).
- No installed app currently claims that link.
- PrusaSlicer 2.9.4 source already reads Bambu's multi-file models and color paint. It does not read Bambu's support, seam or fuzzy-skin paint names. It reads settings only from its own `Slic3r_PE.config` files.
- PrusaSlicer 2.9 supports several beds in one project.
- Installed: PrusaSlicer 2.9.8. Selected: "Prusa CORE One HF0.4 nozzle", "0.20mm BALANCED @COREONE HF0.4", "Generic PLA @COREONE HF0.4".

Not yet checked: a live MakerWorld link, and which hosts it downloads from.

## Behavior
1. The app receives the link, downloads the file and shows a small progress window only if that takes more than a moment.
2. It converts the file and saves it in `~/Downloads/MakerWorld for Prusa/` by default, or the folder chosen in the app's window. If that folder is unavailable it uses the default and says so, never overwriting an existing file.
3. It opens the result in PrusaSlicer.
4. If something was not carried over, it shows a short list. Otherwise it stays silent.

Dropping a downloaded Bambu `.3mf` onto the app does the same thing.

## Conversion rules
- **Printer:** the one currently selected in PrusaSlicer.
- **Print profile:** the installed profile for that printer nearest in layer height, preferring BALANCED. It supplies speeds, accelerations and line widths.
- **Design settings laid on top:** layer heights, wall count, top and bottom layers, infill density and pattern, supports, brim, raft, seam position, ironing, fuzzy skin and spiral vase. This includes per-object and per-part overrides and variable layer height.
- **Filament:** matched by type to an installed Prusa profile. With no match, keep the selected filament and say so.
- **Paint:** color, support, seam and fuzzy-skin paint are carried over.
- **Color changes at a height:** become PrusaSlicer color changes.
- **Plates:** each Bambu plate becomes a PrusaSlicer bed, re-centered for the 250 x 220 mm bed. Anything too large is reported.
- **Never copied:** start, end or custom G-code, speeds, accelerations, temperatures, cooling, retraction and flow.
- **No PrusaSlicer equivalent:** use the Prusa profile's value and report it.

## Limit to know about
The selected printer has no multi-color unit. Painted colors stay in the project, but painted models will print in one color. Color changes at a height can still be done by swapping filament by hand.

## Safety
Any website can trigger the link, so the app accepts HTTPS only, downloads without asking only from known MakerWorld hosts, asks before using any other host, limits download and unpacked size, and accepts only valid 3MF files.

## Testing
- Automated tests for link parsing, setting mapping, paint, plates and malformed files.
- Slice converted samples with the installed PrusaSlicer and check that the G-code holds Prusa's start code and temperatures plus the designer's settings.
- One real click on MakerWorld, using Michael's signed-in browser.

## Left to the builder
Code structure, app name and icon, exact wording. The app installs to `~/Applications`.
