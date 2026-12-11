# Developing Horizontal

Horizontal is a PCB design tool for macOS and iPadOS.

**Horizontal is experimental software and should not be used in any production capacity. It comes with absolutely no warranty, will probably destroy your data, waste your time, and set your computer on fire.**

## Build

Building needs Xcode 27.1 or later and two Homebrew packages, which the
OpenCascade build uses:

```sh
brew install cmake ninja
```

The Python package and MCP server (`make python`, `make python-test`) also
need uv:

```sh
brew install uv
```

Then:

```sh
make          # Debug build of the macOS app
make run      # build it, then launch it
make release  # Release build
make ios      # build for the iOS Simulator
make visionos # build for the visionOS Simulator
make test     # run the test suite
make help     # list every target
```

The first build also compiles the vendored OpenCascade static libraries, which
takes tens of minutes. `make deps` rebuilds them
explicitly. 

A signed build uses two iCloud capabilities, which the App ID
`com.twarge.app.horizontal` must have: iCloud Documents with the container
`iCloud.com.twarge.app.horizontal`, for the Horizontal folder in iCloud Drive,
and the key-value store, through which the preferences that describe the
person (colours, line widths, canvas and router options, the DigiKey client
ID and Arrow login) follow them between devices. Those that describe one
device or one document stay on it. The distributors' secrets (DigiKey client
secret, Arrow and Mouser API keys) are synchronizable keychain items, so they
travel through iCloud Keychain unless Settings' Sync Distributor Credentials
with iCloud is off (it is on by default; off, the client ID, login and
secrets stay on the device); that needs no capability beyond a signed
build's own application identifier. A build without it, such as `swift test`
or the command line tool, keeps them in the keychain on the machine.

## Automation

The model, exporters, and checks run without the app through one JSON-RPC
dispatcher: a `horizontal` command line tool, a dynamic library that the
`python/` package loads with ctypes, an MCP server for Codex and Claude Code on top of
that package, and a live channel the app serves while a document is open so
the same calls reach unsaved state and edits land on the undo stack.
`make native python` builds it; [automation.md](automation.md) has the method list, the
edit vocabulary, and what remains.

For Codex, install the plugin, which brings the MCP server and skills for
connection setup, reviews, edits and fabrication outputs ([codex.md](codex.md)):

```sh
codex plugin marketplace add twarge/horizontal
codex plugin add horizontal@twarge
```

**Settings > AI Agent Access** in the app has the basic setup steps and commands.

For Claude Code, install the plugin, which brings the same MCP server and skills
for reviews, edits and fabrication outputs ([claude-code.md](claude-code.md)):

```sh
claude plugin marketplace add twarge/horizontal
claude plugin install horizontal@twarge
```

## Screenshots

The README's screenshots, in `docs/screenshots/`, are made by
`scripts/screenshots.sh`; `make screenshots` runs it and installs what it
makes. It builds the app, opens the demo project in the iPhone and iPad
simulators and on the Mac, in light and dark, and captures each shot; its
header says what it needs and which shots it can't make. The Mac shots take
over the screen for a few minutes and need it unlocked.

The demo, `scripts/screenshots/demo/usb-io.horizontal`, is a made-up board
(USB-C, a microcontroller and an I/O header) built from horizon-pool parts by
`scripts/screenshots/make-demo-board.py`.
It is committed, so taking the screenshots needs no pool; the script is for
changing the design.

The app's side is screenshot mode, launch arguments that are inert unless
`-ScreenshotMode YES` is among them (`HorizontalScreenshotMode.swift`).

## Licensing

Horizontal is Apache 2.0 — see [`LICENSE`](../LICENSE).

Third-party licence texts ship inside the app at
`Contents/Resources/ThirdPartyLicenses/`, which is where the About panel points.
`scripts/copy-third-party-licenses.sh` puts them there as a build phase, and a
Release build fails if any is missing.

**Open CASCADE Technology 8.0.1**
(STEP model import) is LGPL 2.1 with the Open CASCADE exception, and is linked
statically, so a release has to let someone rebuild the app against a
modified OCCT. That is what the `Vendor/OCCT` submodule is for: it pins the
`V8_0_1` tag, and `make deps` reproduces the exact static build the app links
(third-party dynamic dependencies off, RapidJSON on).

The other bundled components — RapidJSON (MIT), mapbox/earcut.hpp (ISC), Clipper
(Boost 1.0), and the Hershey stroke font tables generated from OpenCV 4.4.0
(BSD 3-Clause) — need only their notice, which is what ships. The Hershey vector
outlines themselves are the work of Dr A. V. Hershey at the US National Bureau
of Standards and were never subject to copyright; `Vendor/Hersheyish` holds the
generator and the pinned upstream sources.

**Horizon pool items.** The app ships two padstacks from the
[Horizon pool](https://github.com/horizon-eda/horizon-pool), its Circular via
and Circular via (tented), so a new board has a via without a pool installed.
They are horizon-pool's files, unchanged and under their own uuids, and stay
under its licence, CC BY-SA 4.0 with an exception for designs, not Apache 2.0.
`Sources/HorizontalProjectIO/Resources/horizon-pool` holds them, apart from the
code, with that licence and their attribution.

The screenshots' demo project carries copies of horizon-pool parts in its own
pool, `scripts/screenshots/demo/usb-io.horizontal/pool`, under the same
licence, whose text and attribution sit there beside them. The USB-C
connector's model there is not horizon-pool's: the script draws it.
