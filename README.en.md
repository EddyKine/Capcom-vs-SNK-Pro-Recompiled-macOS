# Capcom vs. SNK Pro for macOS Apple Silicon

[Español](README.md)

Community update for the first **Capcom vs. SNK: Millennium Fight 2000 Pro** (Dreamcast, Japanese GDI **T-1247M**), not Capcom vs. SNK 2. Portable v1.1 carries forward the v0.6.4 K.O. transparency fix and adds optional one-pixel scanlines at 8%, 12% or 18%.

This is an **update for an existing build**, not a clean installer. You need an Apple Silicon Mac, your own matching disc image, and the existing Dreamcomp and Vulkan build laid out as described in the Spanish README. Run `bash CVSNK-Pro-Portable-v1.1-M4.command`. It builds a separate portable folder only after its two startup checks pass. The upstream renderer reference is [Dreamcomp `2f7b7c3`](https://github.com/danielgomesvieira2000/dreamcomp/tree/2f7b7c333e1600ba70c506b86ae1789edf8d5447).

The v0.6.4 K.O. fix was tested in gameplay on a Mac mini M4. The v1.1 installer was checked for syntax, patch compatibility with the reference source, and one synthetic transparency case. No clean installation or end-to-end test of v1.1 with scanlines is claimed.

This unofficial repository contains code and documentation only. It does not redistribute the game, BIOS, extracted files, save files, artwork, libraries or executables. Engine changes follow Dreamcomp's [GPL-2.0 license](LICENSE).
