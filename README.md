# MakerWorld to PrusaSlicer

A Mac app that opens and converts Bamboo files for use in PrusaScluer

Click **Open in Bambu Studio** on MakerWorld and the model opens in PrusaSlicer, set up for your printer.

- Rebuild and install to `~/Applications`: `scripts/install.sh`
- Unit tests: `swift test`
- Slice samples with the real PrusaSlicer: `scripts/slice-check.sh <work folder>`
- Convert one file: `swift run bridge-cli input.3mf output.3mf`

Converted files are saved in `~/Downloads/MakerWorld for Prusa/`. To change that, open the app from `~/Applications` and click **Change Folder…**. Planned work is in `TODO.md`.
