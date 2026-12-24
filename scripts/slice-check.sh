#!/bin/zsh
# Converts generated samples, slices them with the installed PrusaSlicer in parallel
# and checks the G-code. Usage: scripts/slice-check.sh <work folder>
set -u
W=${1:?work folder}; PS=/Applications/PrusaSlicer.app/Contents/MacOS/PrusaSlicer
NAMES=(twoParts plates vase extremes bigPlate bare swap overhang)
mkdir -p "$W"; cd "${0:a:h}/.."
rm -f "$W"/*.gcode(N)
SAMPLES_DIR=$W swift test --filter writeSamples >"$W/build.log" 2>&1 && swift build --product bridge-cli >>"$W/build.log" 2>&1 || { tail -20 "$W/build.log"; exit 1; }
for n in $NAMES; do
  { .build/debug/bridge-cli "$W/$n.3mf" "$W/$n-prusa.3mf" && "$PS" -g --no-binary-gcode -o "$W/$n.gcode" "$W/$n-prusa.3mf"; } >"$W/$n.log" 2>&1 &
done; wait
fail=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi }
has() { grep -qE "^; $2\$" "$W/$1.gcode"; }
count() { grep -cE "$2" "$W/$1.gcode"; }
for n in $NAMES; do
  check "$n slices" "[ -s '$W/$n.gcode' ]"
  check "$n has no Bambu values" "! grep -qE 'BAMBU_START|^; .* = (999|19999|299)\$|^M[0-9]+ .*[SPT](999|19999|299)\b' '$W/$n.gcode'"
done
check "designer walls, infill, layers" "has twoParts 'perimeters = 4' && has twoParts 'fill_density = 25%' && has twoParts 'fill_pattern = gyroid' && has twoParts 'layer_height = 0.16'"
check "Prusa PLA temperature" "has twoParts 'temperature = 225' && grep -qE '^M10[49] .*S2[0-9]{2}' '$W/twoParts.gcode'"
check "vase mode" "has vase 'spiral_vase = 1'"
check "nozzle limit" "has extremes 'layer_height = 0.3'"
check "color change pauses once" "[ \$(count swap '^M600') = 1 ]"
steps() { grep '^;Z:' "$W/$1.gcode" | cut -d: -f2 | awk 'NR>1{printf "%.2f\n",$1-p}{p=$1}' | sort -u | wc -l; }
check "variable layer height" "[ \$(steps swap) -gt 10 ] && [ \$(steps twoParts) -lt 4 ]"
check "supports are generated" "[ \$(count overhang '^;TYPE:Support') -gt 10 ] && has overhang 'support_material_style = organic'"
check "PETG picks a PETG preset" "has overhang 'filament_type = PETG'"
exit $fail
