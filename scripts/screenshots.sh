#!/bin/zsh
# Regenerates Horizontal's screenshots, light and dark, on the iPhone, the
# iPad and the Mac.
#
#   scripts/screenshots.sh [-o <folder>] [--no-build] [--install] [iphone] [ipad] [macos]
#
# Each run builds the app and captures every shot below in both appearances.
# The shots are of scripts/screenshots/demo/sensor-node.horizontal, a small
# made-up board (a USB data logger) built from horizon-pool parts by
# scripts/screenshots/make-demo-board.py; it is committed, so a run needs no
# pool and no network, and two runs give the same pictures. Voice control is
# shown without the microphone: screenshot mode hands it the sentence to have
# heard (-ScreenshotVoice). With --install the images go into
# docs/screenshots/ as AVIF, where README.md (Horizontal's web page) shows
# them. scripts/screenshots/kit.sh has the rest: the options, where files go,
# and what the Mac shots need. `make screenshots` runs it with --install.
#
# The iPad's shot is in portrait. The old web page's landscape iPad shots
# (Horizontal-iPad-Board and -Schematic) are not made, and not in
# docs/screenshots: nothing turns a simulator without a window in Xcode 27
# (simctl cannot, and iPadOS ignores an app's own request).
#
# The Mac's screen has to be unlocked for the Mac shots; the script stops
# with a message if it is not.
set -euo pipefail
cd "${0:A:h}/.."

APP=Horizontal
PLATFORMS=(iphone ipad macos)
source scripts/screenshots/kit.sh
kit_start "$@"

APPEARANCES=(light dark)
BUNDLE_ID=com.twarge.app.horizontal
DERIVED=build/ScreenshotsDerivedData
DEMO=scripts/screenshots/demo/sensor-node.horizontal
IPHONE="iPhone 17 Pro"                    # 1206x2622, the App Store's 6.3-inch size
IPAD="iPad Pro 13-inch (M5)"              # 2064x2752 in portrait, the App Store's 13-inch size

# The microcontroller and its decoupling capacitors: on the board, framed by
# the capacitors either side of it; on its sheet, with those above and below;
# and both at once, in a list that frames it in the schematic and the board.
QFN_BOARD="C202,C204,C205,C206"
QFN_SHEET="U201,C201,C206,C207,R201"
QFN_BOTH="U201,C201,C202,C204,C206,C207,R201"

# One shot per line: name | arguments. An empty name is the main shot; the
# names are the ones README.md shows. The arguments are described in
# Sources/HorizontalNative/Utilities/HorizontalScreenshotMode.swift. On the
# Mac they start with the window's size in points.
MAC_SHOTS=(
    "|1440x880 -ScreenshotPanes schematic,board -ScreenshotSheet MCU -ScreenshotSelect U201 -ScreenshotInspector YES -ScreenshotFrame $QFN_BOTH"
    "Board|1440x880 -ScreenshotPanes board -ScreenshotHighlight +3V3 -ScreenshotFrame fit"
    "Schematic|1440x880 -ScreenshotPanes schematic -ScreenshotSheet Analog -ScreenshotFrame fit"
)
IPHONE_SHOTS=(
    "Schematic|-ScreenshotPanes schematic -ScreenshotSheet MCU -ScreenshotFrame $QFN_SHEET"
    "Board|-ScreenshotPanes board -ScreenshotFrame $QFN_BOARD"
    "Voice|-ScreenshotPanes board -ScreenshotFrame $QFN_BOARD -ScreenshotVoice Highlight_C_203_and_C_205."
)
IPAD_SHOTS=(
    "|-ScreenshotPanes schematic,board -ScreenshotSheet MCU -ScreenshotSelect U201 -ScreenshotFrame $QFN_BOTH"
)
# Arguments are split at spaces; an underscore in one stands for a space.

# What every launch has: screenshot mode, the theme, and no offer of Horizon's
# pool (which a fresh container would make).
common_arguments() {  # appearance
    print -rl -- -ScreenshotMode YES -appearance.appTheme $1 -Horizontal.defaultPoolOffer.dontAsk YES
}

# The words of a shot's arguments, with underscores back to spaces.
shot_words() {
    local word
    for word in ${(s: :)1}; do
        print -r -- "${word//_/ }"
    done
}

# --- iPhone and iPad ---------------------------------------------------------------

if { kit_wants iphone || kit_wants ipad } && (( KIT_BUILD )); then
    kit_step "Building for the iOS Simulator"
    xcodebuild -project Horizontal.xcodeproj -scheme Horizontal -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath $DERIVED -quiet build
fi

# sim_shot <udid> <out file> <device type> <arguments...>
# kit_sim_shot, but for a document app. Each launch starts as a first launch
# does, from the document browser, with a fresh copy of the demo in the app's
# tmp/Screenshots: iOS would otherwise reopen the last document itself. The
# app opens the copy, sets up the shot and notes in tmp/ScreenshotReady that
# it has; only then does the capture look for a still screen, since the
# browser and the blank window before it can stand still for seconds.
sim_shot() {
    local udid=$1 out=$2 type=$3; shift 3
    local data=$(kit_sim_data $udid $BUNDLE_ID) attempt waited ready
    for attempt in 1 2 3; do
        xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
        rm -rf "$data/Library/Saved Application State" "$data/tmp/ScreenshotReady" "$data/tmp/Screenshots"
        mkdir -p "$data/tmp/Screenshots"
        cp -R $DEMO "$data/tmp/Screenshots/"
        xcrun simctl launch $udid $BUNDLE_ID -ScreenshotDocument "${DEMO:t:r}" "$@" >/dev/null \
            || kit_fail "could not launch $BUNDLE_ID"
        for waited in {1..120}; do
            [[ -f $data/tmp/ScreenshotReady ]] && break
            sleep 1
        done
        if [[ -f $data/tmp/ScreenshotReady ]]; then
            ready=$(stat -f %Fm "$data/tmp/ScreenshotReady")
            KIT_UDID=$udid
            KIT_SETTLE_DELAY=3 kit_settle "$KIT_OUT/capture/$out" _kit_sim_capture
            # iOS can tear the scene down and open the document again in the
            # same process, mostly just after an appearance switch; the app
            # then takes the marker away. Such a capture is made again.
            if [[ $(stat -f %Fm "$data/tmp/ScreenshotReady" 2>/dev/null) == $ready ]]; then
                kit_frame "$KIT_OUT/capture/$out" "$type" "$KIT_OUT/web/$out"
                return 0
            fi
            kit_warn "the demo was opened again while $out was captured; trying again"
            continue
        fi
        kit_warn "the demo had not opened after two minutes for $out; trying again"
    done
    kit_fail "the demo never opened for $out"
}

# sim_platform <platform> <name in the file names> <device type> <shots...>
sim_platform() {
    local platform=$1 label=$2 device=$3 udid look entry name arguments; shift 3
    kit_wants $platform || return 0
    kit_step "Preparing $APP Screenshots ($device)"
    udid=$(kit_sim "$device")
    kit_sim_install $udid $DERIVED/Build/Products/Debug-iphonesimulator/Horizontal.app
    for look in $APPEARANCES; do
        # Switched with the app closed, and given time to finish redrawing:
        # an app launched straight after the switch can stay black.
        xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
        kit_sim_appearance $udid $look
        sleep 10
        for entry in "$@"; do
            IFS='|' read -r name arguments <<< "$entry"
            kit_step "$label $look ${name:-main}"
            sim_shot $udid "$(kit_name $label "$name" $look)" "$device" \
                "${(@f)$(common_arguments $look)}" "${(@f)$(shot_words "$arguments")}"
        done
    done
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    kit_sim_appearance $udid light
    xcrun simctl shutdown $udid 2>/dev/null || true
}

sim_platform iphone iPhone "$IPHONE" "${IPHONE_SHOTS[@]}"
sim_platform ipad iPad "$IPAD" "${IPAD_SHOTS[@]}"

# --- Mac ---------------------------------------------------------------------------

if kit_wants macos; then
    if (( KIT_BUILD )); then
        kit_step "Building for macOS"
        xcodebuild -project Horizontal.xcodeproj -scheme Horizontal -configuration Debug -destination platform=macOS \
            -derivedDataPath $DERIVED CODE_SIGNING_ALLOWED=NO -quiet build
    fi
    # The kit's Mac lock, taken here: kit_mac_lock (KIT_VERSION=1 and 2) sets its
    # EXIT trap inside a function, and zsh runs such a trap as the function
    # returns, which would let the lock go at once. Set at the top level, the
    # trap holds the lock until the script exits.
    until mkdir "$KIT_LOCK" 2>/dev/null; do
        holder=$(cat "$KIT_LOCK/pid" 2>/dev/null || true)
        [[ -n $holder ]] && ! kill -0 $holder 2>/dev/null && rm -rf "$KIT_LOCK" && continue
        (( ${waiting:-0} )) || kit_step "Waiting for another app's screenshots to finish with the Mac"
        waiting=1
        sleep 2
    done
    print $$ > "$KIT_LOCK/pid"
    KIT_HAS_LOCK=1
    trap 'rm -rf "$KIT_LOCK"' EXIT INT TERM

    # A locked screen puts loginwindow in front, and the kit then throws
    # every capture away.
    [[ $(lsappinfo info -only name "$(lsappinfo front)") != *loginwindow* ]] \
        || kit_fail "the Mac's screen is locked: unlock it and run '${0:t} --no-build macos'"

    app=$(kit_mac_copy $DERIVED/Build/Products/Debug/Horizontal.app $BUNDLE_ID.screenshots)
    # kit_mac_shot (KIT_VERSION=1 and 2) looks for the app with `pgrep | head`,
    # which under pipefail ends the script, saying nothing, when the app is
    # not up at the first look.
    set +o pipefail
    for look in $APPEARANCES; do
        for entry in $MAC_SHOTS; do
            IFS='|' read -r name arguments <<< "$entry"
            words=("${(@f)$(shot_words "$arguments")}")
            out=$(kit_name macOS "$name" $look)
            kit_step "macOS $look ${name:-main}"
            # A fresh copy each time, so that nothing a shot leaves in the
            # project reaches the next, nor the repository. Its extension
            # hidden, as Finder does for a document made in Horizontal, so
            # that the window is titled "sensor-node".
            rm -rf "$KIT_WORK/demo"
            mkdir -p "$KIT_WORK/demo"
            cp -R $DEMO "$KIT_WORK/demo/"
            SetFile -a E "$KIT_WORK/demo/${DEMO:t}"
            # The app sets the shot up a few seconds after its window comes
            # up, and the window can stand still in between.
            KIT_SETTLE_DELAY=8 kit_mac_shot "$app" "$out" --open "$KIT_WORK/demo/${DEMO:t}" -- \
                "${(@f)$(common_arguments $look)}" -ScreenshotWindow $words[1] $words[2,-1]
        done
    done
    # The copy claims Horizon projects, as Horizontal does: take it out of
    # Launch Services so that Finder never offers it for them.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -u "$app" 2>/dev/null || true
fi

kit_finish
