# Horizontal

<p style="text-align:center;">
  <a href="https://apps.apple.com/us/app/horizontal-pcb/id6781505835?mt=12">
    <img class="appstore-badge" alt="Download Horizontal on the App Store" src="https://twarge.com/img/app-store-badge.svg">
  </a>
</p>

Horizontal designs printed circuit boards on the Mac, iPad and iPhone. It opens and edits [Horizon EDA](https://horizon-eda.org) projects (`.hprj` and `.horizontal`) and writes them as Horizon does. It needs macOS 27, iPadOS 27 or iOS 27.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-macOS-dark.avif">
  <img src="docs/screenshots/Horizontal-macOS.avif" alt="Horizontal on macOS: the schematic beside the board, with the microcontroller selected on both and its details in the inspector">
</picture>

Horizontal starts read-only: it saves nothing until you turn off Read-only in Settings.

## Board

Place parts, route tracks, pour planes and check the board against its rules. Highlight a net to follow it. A part selected on the board, in the schematic or in the 3D view is selected in all three.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-macOS-Board-dark.avif">
  <img src="docs/screenshots/Horizontal-macOS-Board.avif" alt="The board view, with the 3.3 V net highlighted">
</picture>

## 3D view

The board in 3D, with each part's STEP model on it. Turn it with the trackpad or the mouse, or jump to the top, the bottom or a side.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-macOS-3D-dark.avif">
  <img src="docs/screenshots/Horizontal-macOS-3D.avif" alt="The 3D view of a small board: a USB-C connector at one end, a regulator, the microcontroller in the middle and a pin header at the other end">
</picture>

## Schematic

Blocks and sheets are in the sidebar. Nets, labels, junctions, buses, net ties and power symbols are each a layer you can hide.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-macOS-Schematic-dark.avif">
  <img src="docs/screenshots/Horizontal-macOS-Schematic.avif" alt="The schematic view: a USB-C connector, a regulator, the microcontroller and a pin header on one sheet, with the blocks and sheets in the sidebar">
</picture>

## Export

Gerber and ODB++ for fabrication, pick and place, a bill of materials, a schematic PDF, a board drawing, DXF and a STEP model. On the Mac, Quick Look and Finder thumbnails show a project without opening it.

## Voice control

Press the microphone in the toolbar (⌥⌘L on the Mac) and talk to the design. Speech is recognized on the device, and Horizontal learns the project's reference designators and net names before it listens.

- **Highlight, select, zoom to**: "highlight C123", "zoom to R18", "select the ground net", "highlight the capacitors". Nets match the way they're said: "3.3 volts" is 3V3, "DAC chip select" is DAC_CS.
- **Several at once**: "zoom to C48, C49 and C50", "highlight the nets between C48 and C50".
- **Follow-ups**: after "highlight C50", "zoom" and "select it" mean C50.
- **Views**: "show the board", "show 3D", "the ADC sheet", "next sheet", "top silkscreen", "show the bottom".
- **Undo, redo, clear the highlight.**

An ambiguous name is read back ("123 could be C123, R123"), not guessed. Siri can show a view ("show the board in Horizontal") and start or stop listening.

## iPad and iPhone

The same projects open on iPad and iPhone. On iPhone a bar along the bottom switches between the sheet list, the schematic, the board and the 3D view; say "highlight C3 and C4" and both light up.

<div style="max-width:32em; margin:1.5em auto;">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-iPad-dark.avif">
    <img src="docs/screenshots/Horizontal-iPad.avif" alt="Horizontal on iPad in portrait: the blocks and sheets in the sidebar, and the microcontroller selected on its sheet and on the board side by side">
  </picture>
</div>

<div style="display:flex; flex-wrap:wrap; gap:1em; justify-content:center; margin:1.5em 0;">
  <div style="flex:1 1 12em; max-width:16em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-iPhone-Schematic-dark.avif">
      <img src="docs/screenshots/Horizontal-iPhone-Schematic.avif" alt="The schematic on iPhone: a sheet of a project, with the sheet list, schematic, board, and 3D view switches along the bottom">
    </picture>
  </div>
  <div style="flex:1 1 12em; max-width:16em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-iPhone-Board-dark.avif">
      <img src="docs/screenshots/Horizontal-iPhone-Board.avif" alt="The board on iPhone, zoomed in on a QFN and its decoupling capacitors">
    </picture>
  </div>
  <div style="flex:1 1 12em; max-width:16em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Horizontal-iPhone-Voice-dark.avif">
      <img src="docs/screenshots/Horizontal-iPhone-Voice.avif" alt="Horizontal listening on iPhone: saying highlight C 3 and C 4 has lit both capacitors on the board, with the transcript and result shown over the canvas">
    </picture>
  </div>
</div>

## AI agents

Claude Code and Codex can read, review, edit and export your designs through Horizontal's MCP server: turn it on in Settings > AI Agent Access, and see the setup for [Claude Code](https://github.com/twarge/horizontal/blob/main/docs/claude-code.md) or [Codex](https://github.com/twarge/horizontal/blob/main/docs/codex.md).

## Support

Report issues on [GitHub](https://github.com/twarge/horizontal/issues). To build Horizontal or work on it, see [docs/development.md](https://github.com/twarge/horizontal/blob/main/docs/development.md).
