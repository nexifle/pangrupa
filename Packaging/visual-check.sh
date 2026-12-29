#!/bin/sh
# Pangrupa — headless visual verification.
#
# Renders the real app under Xvfb with the Cairo renderer, waits until the app
# reports it is in the requested state (the `.preview-ready` marker that
# DemoSupport writes), captures the window with ImageMagick and stops the app.
#
#   Packaging/visual-check.sh            every state + the smoke run, then verify
#   Packaging/visual-check.sh <state>    one frame
#   Packaging/visual-check.sh verify     re-check the frames already captured
#   Packaging/visual-check.sh check      validate the state list and print the
#                                        state -> --preview table, nothing else
#   Packaging/visual-check.sh --help     this text plus the resolved table
#
# states:
#   empty     a fresh data dir, no parts
#   chat      a seeded part in the default light theme
#   light     the same part in the light theme (explicit — identical to chat)
#   running   a turn frozen in flight (running card, progress chip, spinner)
#   model     the studio focus: export menu open
#   guides    a part built with precision guides: the dimension lines in the viewer
#   guides-off  the guides part after clicking the dock toggle: no guide pixels
#   guides-dark the guides part after the theme toggle: ink labels, dark field
#   dark      the same part in the dark theme
#   settings  the settings sheet
#   acp       the settings sheet with the ACP provider selected
#   narrow    the tabbed layout in an 820x900 window
#   error     a failed turn: error banner, try again, error detail
#   repaired  a turn whose first script failed and whose repair round built the part
#   attach    attachments waiting in the composer
#   photo     a sent photo and a photo still attached
#   busy      a send refused while a turn runs: the notice
#   saved     the settings sheet just after Save
#   1024      the same part in a 1024x720 window
#   wide1100  the same part in a 1100x760 window (inspector panel, tabs)
#   shrink    wide and settled, then resized down to 1100x760 — the same layout
#             a launch at that size reaches (a live resize reaches the layout a
#             launch does). The two frames differ at most by the composer caret's
#             blink phase or by sub-pixel AA on the breadcrumb hairline (17 px in
#             one column on the 2e264499 pass, 25 px hairline on an earlier pass,
#             0 px when the caret phase matches); the pair is allow-listed as one
#             picture, never asserted byte-equal
#   i-theme   real interaction captures, no --preview state behind them: the
#   i-typed   app after a real click or real typed keys. i-theme, i-typed,
#   i-send    i-send, i-suggestion, i-copy, i-dock, i-export, i-new, i-saved
#   …         and i-cancel (see the i-* cases for what each one clicks)
#   smoke     real interactions through xdotool, one frame per step
#
#   probe     not a frame: three gestures measured in changed bytes, run first
#             in `all` so a window that ignores input fails before any capture
#
# Frames land in Packaging/out/visual/ (override with PANGRUPA_SHOTS=DIR). A
# run that captures builds first (`swift build`, aborted unless green) and
# records the binary in `.manifest`; a rebuild during the run fails it.
#
# Every capture is checked as it is taken: the window must have appeared, the
# app must have reached the marker, the app must still be alive, the PNG must
# not be one flat colour, typed text must be readable in the composer, and a
# `smoke` step must change the frame. `verify` then fails when two different
# frames are byte-identical, except inside a documented class — members of one
# class are the same picture reached two ways: chat / light / i-cancel, dark /
# i-theme, wide1100 / shrink (a live resize reaches the layout a launch does),
# model / i-export (the export menu), saved / i-saved (the save ack).
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/.build/debug/pangrupa"
OUT="${PANGRUPA_SHOTS:-$ROOT/Packaging/out/visual}"
SCREEN="${PANGRUPA_SCREEN:-1440x900x24}"

STATES="empty chat light running model guides guides-off guides-dark dark settings acp error repaired attach photo busy saved 1024 wide1100 shrink i-theme i-typed i-send i-suggestion i-copy i-dock i-export i-new i-saved i-cancel narrow smoke"

# ---------------------------------------------------------------- the state table
#
# Two different things share one word here: the *frame* name (the entries of
# STATES, which become `<name>.png`) and the *preview* the app is asked for with
# `--preview <state>`. They are the same for most states and not for the rest:
# `guides-off`, `guides-dark`, `1024`, `wide1100`, `shrink`, `smoke`, `probe` and
# the `i-*` frames are produced by driving the window from a state the app can
# draw on its own — a click, a key or a resize (see the dispatch below).
#
# The app falls back to `.chat` for a `--preview` name it does not know
# (`PreviewState(rawValue:) ?? .chat` in Sources/pangrupa/DemoSupport.swift), so
# a typo that reached it would render a perfectly valid-looking, wrong frame.
# Two guards stop that: check_states refuses a state no branch here can produce
# (before anything is built or launched), and the `.preview-ready` marker the
# app writes after `apply` is asserted to equal the preview that was asked for.

# The `PreviewState` cases, read from the app's own source rather than copied
# here: a hand-kept list could drift from the enum and green-light a wrong frame.
PREVIEW_STATES="$(awk '
    /enum PreviewState[[:space:]]*:/ { inside = 1; next }
    inside && /^\}/ { exit }
    inside && $1 == "case" { name = $2; sub(/,$/, "", name); print name }
' "$ROOT/Sources/pangrupa/DemoSupport.swift" 2>/dev/null | tr '\n' ' ')"

is_preview_state() {
    case " $PREVIEW_STATES " in
        *" $1 "*) return 0 ;;
    esac
    return 1
}

# Frames this harness produces itself, from one of the previews above: what the
# window is put through to reach them is in the dispatch (`--inside`).
HARNESS_ONLY="guides-off guides-dark 1024 wide1100 shrink smoke probe i-theme i-typed i-send i-suggestion i-copy i-dock i-export i-new i-saved i-cancel"

# The branch labels of the capture dispatch below, read from this file: a frame
# this harness drives needs its own arm there. One that had none would reach the
# `*)` fallback and fail at capture time, twenty minutes into a pass — this
# catches that before it starts (it is exactly how `1024` was found).
DISPATCH_STATES=$(awk '
    /^    case "\$STATE" in$/ { n++; if (n == 2) { inside = 1; next } }
    inside && /^    esac$/ { exit }
    inside && /^        [a-z0-9| *-]+\)$/ {
        line = $0; sub(/^ +/, "", line); sub(/\)$/, "", line)
        m = split(line, parts, / *\| */)
        for (i = 1; i <= m; i++) if (parts[i] != "*") print parts[i]
    }
' "$0" | tr '\n' ' ')

# The one table that says what the app is asked for. Every value it can return
# has to be a `PreviewState` case (check_states asserts that), and every state
# that is not a preview of its own has its gesture in the dispatch.
preview_for() {
    case "$1" in
        # A fresh data dir: the suggestion cards, nothing built. The i-suggestion
        # frame clicks one of those cards from here.
        empty | i-suggestion) echo empty ;;
        # The seeded part in the default light theme: the base every window-size
        # and interaction frame starts from. `light` is the app's own name for
        # this state; the byte-identical pairs `verify` tolerates are listed
        # there (`chat`/`light`/`i-cancel`, `dark`/`i-theme`, `wide1100`/`shrink`,
        # `model`/`i-export`, `saved`/`i-saved`).
        chat | narrow | 1024 | wide1100 | shrink | smoke | probe | i-theme | i-typed | \
            i-send | i-copy | i-dock | i-export | i-new | i-saved | i-cancel) echo chat ;;
        # The guides part; the two toggles switch the guides or the theme off
        # from it, and `narrow` is the same shell at 820 px.
        guides | guides-off | guides-dark) echo guides ;;
        # Everything else is its own preview.
        *) echo "$1" ;;
    esac
}

# Refuse a state nobody here knows how to produce, before the build and before
# the window: a frame that came from a silent fallback to `chat` looks fine and
# is wrong, which is the one failure this harness exists to prevent.
check_states() {
    if [ -z "$PREVIEW_STATES" ]; then
        echo "visual-check: could not read the PreviewState cases from $ROOT/Sources/pangrupa/DemoSupport.swift" >&2
        exit 2
    fi
    for state in "$@"; do
        is_preview_state "$state" && continue
        case " $HARNESS_ONLY " in
            *" $state "*)
                if ! is_preview_state "$(preview_for "$state")"; then
                    echo "visual-check: unknown state: $state — it maps to preview '$(preview_for "$state")', which is not a PreviewState of the app" >&2
                    echo "  PreviewState cases the app declares: $PREVIEW_STATES" >&2
                    exit 2
                fi
                case " $DISPATCH_STATES " in
                    *" $state "*) continue ;;
                esac
                echo "visual-check: $state is a harness frame but the capture dispatch has no branch for it" >&2
                echo "  branches the dispatch has: $DISPATCH_STATES" >&2
                exit 2 ;;
        esac
        echo "visual-check: unknown state: $state" >&2
        echo "  PreviewState cases the app declares: $PREVIEW_STATES" >&2
        echo "  frames this harness drives itself: $HARNESS_ONLY" >&2
        exit 2
    done
}

# Where the pointer goes for the interactions (`probe`, `smoke`, `i-*`), in
# screen pixels of a 1440x900 frame. These are the only layout-dependent
# numbers in this script: the positions of the controls in the shell. Every
# interaction asserts that the frame changed, so a control that moved fails
# the run instead of silently doing nothing.
COMPOSER_X=400;   COMPOSER_Y=846    # the composer field at the bottom of the chat column
SETTINGS_X=75;    SETTINGS_Y=843     # the Settings row at the bottom of the sidebar
# Save and Cancel in the settings sheet's footer. The sheet is 820 x 620 at
# (310,140)-(1129,760) in a 1440x900 frame whether it is opened by a click or
# drawn by `--preview settings`, so the footer row is at y = 746 for both.
SAVE_X=1081;      SAVE_Y=746          # Save (pill 1052-1110 x 729-763)
# Pixel the save poll reads to tell the `Saved` acknowledgement from the live
# Save button: the pill's fill, not its label. The ack is a confirmation pill
# filled with accentSoft (luma 207) carrying an espresso `Saved` label, and the
# label's stem sits on (1065,746) (luma 142) — that pixel read 203 only while
# the ack was an empty pale pill, and the label's edge moved it under the old
# 150 threshold. The live Save is espresso here (luma 57).
SAVE_PROBE_X=1056; SAVE_PROBE_Y=746
CANCEL_X=1007;    CANCEL_Y=746         # Cancel (text 984-1031)
THEME_X=1406;     THEME_Y=29           # the light/dark toggle in the top bar
SEND_X=605;       SEND_Y=850          # Send inside the composer
SUGGESTION_X=450; SUGGESTION_Y=200    # the first suggestion card (empty workspace)
NEW_X=206;        NEW_Y=101           # + New at the top of the parts panel
COPY_X=511;       COPY_Y=293          # Copy in the code-card header (492 was inside the code body)
# The Copy button's crop for the acknowledgement poll: the `Copy` label sits at
# x 493-528, y 285-297 and the next control in that header (`Collapse`) starts
# at x 555, so this window holds the label and nothing else that can repaint.
COPY_CROP="78x26+470+280"
# The `Copied` acknowledgement is a wider, right-aligned label: measured on the
# frozen binary, `Copy` starts at x 495 and `Copied` at x 483, so the 13-px band
# left of the plain label (x 482-494, y 285-298) holds the ack and nothing
# else. Light pixels there at 60%: provisional real `Copied` frame 48, `chat`
# 0, the hovered `Copy` 0 (hover only darkens the label — it cannot create
# light pixels), the pressed frame 0. Half the observed value is the threshold,
# so the gap to 0 is 20.
COPY_ACK_CROP="13x14+482+285"
DOCK_X=966;       DOCK_Y=854          # the guides toggle in the viewer dock
EXPORT_X=1090;    EXPORT_Y=89         # Export in the viewer header

# ---------------------------------------------------------------- inside Xvfb
if [ "${1:-}" = "--inside" ]; then
    STATE="$2"
    DATA="$3"
    # The launcher hands over the snapshot it took after the build.
    BIN="${PANGRUPA_BIN:-$BIN}"
    LOG="$OUT/.log-$STATE.txt"
    export PANGRUPA_DATA_DIR="$DATA"

    fail() {
        # The state's own name is prefixed once: `save_shot` messages carry the
        # step (`i-saved`, `smoke-5-saved`) so a failed smoke step says which.
        case "$*" in
            "$STATE":*) printf 'visual-check: %s\n' "$*" >&2 ;;
            *) printf 'visual-check: %s: %s\n' "$STATE" "$*" >&2 ;;
        esac
        if [ -f "$LOG" ]; then
            printf '%s\n' '--- app log (crash lines, then tail) ---' >&2
            grep -m 3 -E 'Fatal error|Program crashed|crashed' "$LOG" >&2 2>/dev/null
            tail -12 "$LOG" >&2 2>/dev/null
        fi
        # A dead pass must not leave its scratch frames behind: the staleness
        # gate counts every *.png in the folder, dot files included, and a
        # leftover `.ack.png` from twenty minutes ago reads as a frame of this
        # binary. (A killed pass cannot run this — `all` sweeps them at the
        # start of the next one.)
        rm -f "$OUT/.ack.png" "$OUT/.ack.xwd" "$OUT/.ack-head.png" \
            "$OUT/.ack-head-before.png" "$OUT/.ack-retry.png" \
            "$OUT/.copy.xwd" "$OUT/.copy.png" "$OUT/.copy-crop.png" \
            "$OUT/.copy-before.xwd" "$OUT/.copy-before.png" "$OUT/.copy-before-crop.png" \
            "$OUT/.poll.xwd" "$OUT/.i-saved-before.png" "$OUT/.stable.png" \
            "$OUT/.smoke-start.png"
        [ -n "${APP:-}" ] && kill "$APP" 2>/dev/null
        exit 1
    }

    # What the app is asked for comes from one table (`preview_for`), and the
    # state has to be one this harness can actually produce: a silent fallback
    # to `chat` is the failure mode this refuses.
    check_states "$STATE"
    PREVIEW="$(preview_for "$STATE")"

    # Every state starts from an empty data dir of its own: a leftover marker
    # from an earlier run would let the wait loop pass before the app is ready,
    # and a shared dir would leak one state's part into the next.
    rm -rf "$DATA"
    mkdir -p "$DATA" "$OUT"

    "$BIN" --preview "$PREVIEW" > "$LOG" 2>&1 &
    APP=$!

    WIN=""
    I=0
    while [ "$I" -lt 160 ]; do
        # The toolkit keeps a hidden 1x1 helper window; the real one is the
        # only visible match. One X server per run (xvfb-run -a), so this
        # cannot pick up another state's window.
        WIN="$(xdotool search --onlyvisible --name '^Pangrupa$' 2>/dev/null | tail -1)"
        [ -n "$WIN" ] && break
        kill -0 "$APP" 2>/dev/null || fail "the app exited before its window appeared"
        sleep 0.25
        I=$((I + 1))
    done
    [ -n "$WIN" ] || fail "the window never appeared within 40 s"

    case "$STATE" in
        narrow) xdotool windowsize "$WIN" 820 900 ;;
        1024) xdotool windowsize "$WIN" 1024 720 ;;
        wide1100) xdotool windowsize "$WIN" 1100 760 ;;
        *) xdotool windowsize "$WIN" 1440 900 ;;
    esac
    xdotool windowmove "$WIN" 0 0
    # There is no window manager under Xvfb: activate is best effort, focus is
    # what actually decides where keys go.
    xdotool windowactivate "$WIN" 2>/dev/null
    xdotool windowfocus "$WIN" 2>/dev/null

    # A seeded state builds its part with the real engine after the window is
    # up; `DemoSupport` writes the marker once the shell is in the state.
    I=0
    while [ "$I" -lt 480 ]; do
        [ -f "$DATA/.preview-ready" ] && break
        kill -0 "$APP" 2>/dev/null || fail "the app exited before the state was ready"
        sleep 0.25
        I=$((I + 1))
    done
    [ -f "$DATA/.preview-ready" ] || fail "no .preview-ready after 120 s — the state was never reached"
    MARKER="$(cat "$DATA/.preview-ready" 2>/dev/null)"
    [ "$MARKER" = "$PREVIEW" ] || fail "the app reported state '$MARKER', expected '$PREVIEW'"

    # The marker says the model is in the state; the toolkit paints that state
    # about five seconds later (it rebuilds the app graph on its own schedule).
    # So: take the frame right after the marker as the baseline, wait for the
    # first frame that differs from it, then for that one to stop moving.
    # Capturing earlier is exactly how `settings.png` used to come out as
    # `empty.png`. A state that is already right at the marker (empty) and a
    # state that never stops moving (running, busy) both hit a cap and are
    # captured as they are.
    settle() {
        started="$(date +%s)"
        base_hash=""
        change_time=0
        stable_hash=""
        stable_since=0
        while :; do
            kill -0 "$APP" 2>/dev/null || fail "the app exited while the state was settling"
            import -window "$WIN" "$OUT/.probe.png" 2>/dev/null || fail "could not capture a probe frame"
            hash="$(md5sum "$OUT/.probe.png" | cut -d' ' -f1)"
            now="$(date +%s)"
            if [ -z "$base_hash" ]; then
                base_hash="$hash"
            elif [ "$hash" != "$base_hash" ] && [ "$change_time" -eq 0 ]; then
                change_time="$now"
            fi
            if [ "$hash" = "$stable_hash" ]; then
                if [ "$change_time" -gt 0 ] && [ $((now - stable_since)) -ge 2 ]; then break; fi
                if [ "$change_time" -eq 0 ] && [ $((now - started)) -ge 10 ]; then break; fi
            else
                stable_hash="$hash"
                stable_since="$now"
            fi
            if [ "$change_time" -gt 0 ] && [ $((now - change_time)) -ge 8 ]; then break; fi
            [ $((now - started)) -ge 30 ] && break
            sleep 0.25
        done
        rm -f "$OUT/.probe.png"
    }
    settle
    # The first paint lands while the toolkit is still finishing the state
    # change; input sent in that window is lost. Give it a moment to idle.
    sleep 2

    # A real pointer click: give the window the keyboard focus (under Xvfb
    # there is no window manager to do it), move the pointer, pause so the
    # toolkit sees it, press, release. Without the focus step a click focuses
    # the widget but typed keys go to the root window instead.
    click_at() {
        xdotool windowfocus --sync "$WIN" 2>/dev/null
        xdotool mousemove "$1" "$2"
        sleep 0.4
        xdotool mousedown 1
        sleep 0.12
        xdotool mouseup 1
    }

    # The app must still be running and its window still on screen. A crash
    # gives ImageMagick either nothing or a half-painted window, so a frame is
    # never captured from a process that is dying.
    alive() {
        kill -0 "$APP" 2>/dev/null || fail "$1 — the app exited"
        [ -n "$(xdotool search --onlyvisible --name '^Pangrupa$' 2>/dev/null | tail -1)" ] \
            || fail "$1 — the window is gone"
    }

    # Publish a frame that is already on disk: still alive, not blank, and the
    # hash goes into the table `verify` reads.
    publish() {   # $1 name, $2 file
        alive "after capturing $1"
        colours="$(identify -format '%k' "$2" 2>/dev/null)"
        [ "${colours:-0}" -ge 32 ] || fail "$1 looks blank (${colours:-0} colours)"
        LAST_HASH="$(md5sum "$2" | cut -d' ' -f1)"
        printf '%s  %s\n' "$LAST_HASH" "$1" >> "$OUT/.hashes"
        printf 'visual-check: %-22s %s\n' "$1" "$LAST_HASH"
    }

    shot() {
        file="$OUT/$1.png"
        alive "before capturing $1"
        import -window "$WIN" "$file" || fail "could not capture $1"
        publish "$1" "$file"
    }

    # Click Save and capture its acknowledgement. `Saved` is on screen for about
    # a second and the sheet closes on the same timer, and the toolkit paints
    # when it next paints, so a single sleep either side is a coin toss — the
    # frame is polled for instead. The acknowledgement is recognised by the
    # button itself: an enabled Save is espresso (73,54,40), a hovered one
    # (97,80,68), and the disabled `Saved` pill is light (208,202,201) — a
    # changed footer is not enough, because hovering it also repaints it.
    # (97,80,68), and the `Saved` acknowledgement is a confirmation pill filled
    # with accentSoft (215,205,200) — the poll reads that fill at
    # (SAVE_PROBE_X, SAVE_PROBE_Y) = (1056,746), where the ack is luma 206 and
    # the live Save is 57. The pill's label is espresso on that fill, so the
    # pixel the old probe read (1065,746) now lands on the `S` stem edge (luma
    # 142) and a 150 threshold would never see the ack; the fill pixel is the
    # signal, and a changed footer is still not enough on its own, because
    # hovering Save repaints it too.
    # Every crop below is written with `-strip`: ImageMagick stamps tIME and
    # tEXt date:create/date:modify into the PNGs it writes, so two crops of the
    # same pixels taken in different seconds are not byte-identical and `cmp`
    # would call the sheet closed when nothing had moved.
    save_shot() {   # $1 published name, $2 frame taken just before the click
        # The acknowledgement is painted ~0.5-1.0 s after the click and the
        # sheet closes 1.2 s after it, so the `Saved` pill is on screen for a
        # short moment — or, when the close wins the race, never at all. So the
        # poll reads the window with `xwd` (~10 ms) instead of `import` (0.1-1.0
        # s for the whole window, measured), and its three outcomes are told
        # apart in the message: the ack was painted and captured; the pill
        # stayed dark for the whole poll with the sheet still up; the sheet
        # closed before any sample of the ack landed.
        before_head="$OUT/.ack-head-before.png"
        convert "$2" -crop 120x50+310+140 +repage -strip "$before_head" \
            || fail "$1: could not crop the sheet's corner out of $2"
        click_at "$SAVE_X" "$SAVE_Y"
        i=0
        caught=0
        closed=0
        luma=0
        while [ "$i" -lt 120 ]; do
            i=$((i + 1))
            xwd -id "$WIN" -silent -out "$OUT/.ack.xwd" 2>/dev/null \
                || fail "$1: could not capture during the save acknowledgement"
            convert "$OUT/.ack.xwd" "$OUT/.ack.png"
            convert "$OUT/.ack.png" -crop 120x50+310+140 +repage -strip "$OUT/.ack-head.png"
            if ! cmp -s "$OUT/.ack-head.png" "$before_head"; then closed=1; break; fi
            luma="$(convert "$OUT/.ack.png" -crop 1x1+$SAVE_PROBE_X+$SAVE_PROBE_Y +repage -colorspace Gray \
                -format '%[fx:round(255*mean)]' info: 2>/dev/null)"
            if [ "${luma:-0}" -ge 150 ]; then caught=1; break; fi
            sleep 0.02
        done
        if [ "$caught" != 1 ]; then
            if [ "$closed" = 1 ]; then
                fail "$1: the sheet closed before any Saved sample landed ($((i - 1)) polls with the corner unchanged, last pill luma ${luma:-0})"
            fi
            fail "$1: Save never showed its acknowledgement — the pill stayed dark for all $i polls with the sheet still open (luma ${luma:-0})"
        fi
        # Publish the frame as `import` writes it, like every other frame in the
        # set, so `i-saved` stays byte-identical to the `saved` preview state.
        import -window "$WIN" "$OUT/$1.png" 2>/dev/null \
            || fail "$1: could not capture the Saved frame"
        convert "$OUT/$1.png" -crop 120x50+310+140 +repage -strip "$OUT/.ack-head.png"
        imported="$(convert "$OUT/$1.png" -crop 1x1+$SAVE_PROBE_X+$SAVE_PROBE_Y +repage -colorspace Gray \
            -format '%[fx:round(255*mean)]' info: 2>/dev/null)"
        if cmp -s "$OUT/.ack-head.png" "$before_head" && [ "${imported:-0}" -ge 150 ]; then
            printf 'visual-check: %s: Saved on screen, %d polls after the click (pill luma %s)\n' \
                "$1" "$i" "$imported" >&2
        else
            # The import was too slow and the sheet closed meanwhile: the poll
            # frame is the acknowledgement (same pixels, convert-encoded), so
            # publish that and say so rather than claim an import caught it.
            cp "$OUT/.ack.png" "$OUT/$1.png"
            printf 'visual-check: %s: Saved painted and seen at poll %d (luma %s); the import missed the pill, so the poll frame is published\n' \
                "$1" "$i" "$luma" >&2
        fi
        rm -f "$OUT/.ack.xwd" "$OUT/.ack.png" "$OUT/.ack-head.png" "$before_head"
        publish "$1" "$OUT/$1.png"
        return 0
    }

    # A smoke step must change a pixel: the baseline is the previous frame.
    step() {
        BEFORE_HASH="$LAST_HASH"
        shot "$1"
        [ "$LAST_HASH" != "$BEFORE_HASH" ] || fail "step $1 changed nothing — the click or the key missed"
    }

    # Wait until two captures a second apart are identical. A resize reaches
    # the shell in more than one pass (the toolkit reports the new width, the
    # shell rebuilds, the tabs are drawn), so a capture taken between two
    # passes is a layout half applied. Capped so a state that really never
    # stops moving still ends.
    wait_stable() {
        limit="${1:-12}"
        started="$(date +%s)"
        prev=""
        while :; do
            import -window "$WIN" "$OUT/.stable.png" 2>/dev/null || break
            now_hash="$(md5sum "$OUT/.stable.png" | cut -d' ' -f1)"
            [ "$now_hash" = "$prev" ] && break
            prev="$now_hash"
            [ $(( $(date +%s) - started )) -ge "$limit" ] && break
            sleep 1
        done
        rm -f "$OUT/.stable.png"
    }

    # How many bytes two PNGs of the same size differ by; a different length
    # counts as every byte.
    changed_bytes() {
        if cmp -s "$1" "$2"; then echo 0; return; fi
        if [ "$(wc -c < "$1")" != "$(wc -c < "$2")" ]; then wc -c < "$2"; return; fi
        cmp -l "$1" "$2" 2>/dev/null | wc -l | tr -d ' '
    }

    # Text input. `xdotool type` delivers keys in a burst and this toolkit
    # drops them: measured, the field stayed empty in about half the runs even
    # though the caret was already showing and the window had the X focus. One
    # `xdotool key` per character, paced, lands every time.
    type_text() {
        keys=""
        rest="$1"
        i=1
        n=${#1}
        while [ "$i" -le "$n" ]; do
            ch="$(printf '%s' "$1" | cut -c "$i")"
            if [ "$ch" = " " ]; then keys="$keys space"; else keys="$keys $ch"; fi
            i=$((i + 1))
        done
        for k in $keys; do
            xdotool key --delay 60 "$k"
            sleep 0.05
        done
    }

    # Dark pixels in the composer's text area: the placeholder is light grey,
    # typed text is near-black, so this counts characters that are really in
    # the field. Measured in this 130x36+320+824 crop at the 43% threshold
    # (i5-12400, `powersave` governor, Xvfb + GSK_RENDERER=cairo): empty but
    # focused 17 (caret painted) or 0 (caret blinking off), placeholder <= 28,
    # `hello` 91-108, `a 30 mm cube` 218-235.
    composer_ink() {
        import -window "$WIN" "$OUT/.ink.png" 2>/dev/null || { echo 0; return; }
        ink="$(convert "$OUT/.ink.png" -crop 130x36+320+824 +repage \
            -colorspace Gray -threshold 43% -negate \
            -format '%[fx:round(mean*w*h)]' info: 2>/dev/null)"
        rm -f "$OUT/.ink.png"
        printf '%s\n' "${ink:-0}"
    }

    # ---- polling: a paint is waited for, never timed ---------------------
    # The slow CPU governor makes the GTK entry commit about one key per
    # 0.58 s: a single `xdotool key h` paints its ink 565 ms later, five keys
    # in a burst (`xdotool key --delay 60 h e l l o`) all land at +1470 ms —
    # the toolkit queues them, nothing is dropped — and the eleven keys of
    # "a 30 mm cube" need ~6.4 s to commit. A fixed 0.8 s sleep therefore read
    # 17 (the caret) and called a delivered sentence empty. Click commits are
    # the same story: the repaint lands 0.6-1.2 s after the click, so a
    # `sleep 0.5` shoots before a 1.2 s acknowledgement is even painted. This
    # is the second class of false failure caused by a fixed sleep here (the
    # first was `Saved`, now `save_shot`). Every wait below polls instead:
    # `xwd` (~10 ms, measured, against 0.1-1.0 s for `import`) until the thing
    # happened, then until two polls agree so a half-painted frame is never
    # published. The settle sleeps left in the states are the pause AFTER the
    # change, not the wait for it.
    xwd_hash() {
        xwd -id "$WIN" -silent -out "$OUT/.poll.xwd" 2>/dev/null \
            && md5sum "$OUT/.poll.xwd" | cut -d' ' -f1
    }

    # Wait for the window to differ from a hash taken before the gesture.
    # Fails loudly: a gesture that changed nothing never publishes a frame that
    # looks fine.
    wait_change() {   # $1 baseline hash, $2 what was supposed to change, $3 budget s
        limit="${3:-6}"
        started="$(date +%s)"
        while :; do
            kill -0 "$APP" 2>/dev/null || fail "$2: the app exited"
            now_hash="$(xwd_hash)"
            [ -n "$now_hash" ] && [ "$now_hash" != "$1" ] && return 0
            [ $(( $(date +%s) - started )) -ge "$limit" ] && break
            sleep 0.15
        done
        fail "$2 never repainted the window within ${limit} s"
    }

    # Wait for the paint to finish: two consecutive polls identical. Returns 1
    # at the cap instead of failing, because the mid-turn frames (`i-send`,
    # smoke-2-sent) carry an indicator that animates and never goes quiet. A
    # state whose composer holds focus blinks its caret for ever, so wait_quiet
    # burns its cap there too (returns 1, not an error — the callers that can
    # hit it say so where they call it).
    wait_quiet() {   # $1 budget s (default 6)
        limit="${1:-6}"
        started="$(date +%s)"
        prev=""
        while :; do
            now_hash="$(xwd_hash)"
            [ -n "$now_hash" ] && [ "$now_hash" = "$prev" ] && return 0
            prev="$now_hash"
            [ $(( $(date +%s) - started )) -ge "$limit" ] && return 1
            sleep 0.15
        done
    }

    # A pointer moved onto a control repaints it (docs/design.md: Save hover
    # (97,80,68) vs live (73,54,40)), and that repaint lands 0.6-1.2 s later on
    # the slow governor. `wait_quiet` alone cannot see it coming: two polls
    # 0.15 s apart both predate the paint, so it returns at once and the hover
    # is then read as the next gesture's effect (`i-copy` published a plain
    # `Copy` frame that way). So wait out the measured commit latency first,
    # then for the paint to stop.
    hover_settle() {
        sleep 1.2
        wait_quiet 4 || true
    }
    # Light pixels in the 13x14 band left of the plain `Copy` label, where
    # only the wider `Copied` paints: the semantic acknowledgement test (see
    # COPY_ACK_CROP). 48 when the ack is on screen, 0 for everything else.
    copy_ack_ink() {   # $1 full-window image
        convert "$1" -crop "$COPY_ACK_CROP" +repage -colorspace Gray \
            -threshold 60% -format '%[fx:round(mean*w*h)]' info: 2>/dev/null
    }
    # A click that has to repaint the window: point at the control, let the
    # hover repaint land, take the baseline with the pointer already on the
    # control — these buttons repaint on hover, so a baseline taken before the
    # pointer arrives would see the hover as the click's effect — then press and
    # release without moving the pointer again, and wait for the change.
    click_wait() {   # $1 x, $2 y, $3 what the click does
        xdotool windowfocus --sync "$WIN" 2>/dev/null
        xdotool mousemove "$1" "$2"
        sleep 0.4
        hover_settle
        before="$(xwd_hash)"
        before="$(xwd_hash)"
        [ -n "$before" ] || fail "could not read the window before $3"
        xdotool mousedown 1
        sleep 0.12
        xdotool mouseup 1
        wait_change "$before" "$3" 6
    }

    # Click Send and wait for the draft to be consumed: `AppModel.send()` sets
    # composerText = "" on an accepted send (AppModel.swift: "the draft is
    # consumed here and nowhere else"), so the field drops back to its
    # placeholder (0-28 ink). That is the product's own signal that the turn
    # went out; a full-window hash cannot be used here, because the composer
    # still holds focus after typing and its caret blinks for ever (91 <-> 108
    # ink), which `wait_change` would mistake for the click's effect.
    send_wait() {
        click_at "$SEND_X" "$SEND_Y"
        started="$(date +%s)"
        ink=999
        while :; do
            sleep 0.25
            ink="$(composer_ink)"
            [ "${ink:-0}" -lt 60 ] && return 0
            [ $(( $(date +%s) - started )) -ge 10 ] && break
        done
        fail "Send left the draft in the composer ($ink dark pixels 10 s after the click) — the turn did not go out"
    }

    # Type the text into the composer and wait for it to appear. The ink floor
    # is 60 and not 100: `hello` measures 91-108, so 100 was marginal for the
    # probe when the caret is in its off phase. A field that stayed empty is
    # cleared and retried, so the capture can never pass with a silent no-op;
    # three empty attempts fail the state.
    type_into_composer() {
        attempt=0
        while :; do
            if [ "$attempt" -gt 0 ]; then
                # A partial delivery would otherwise be appended to. The clear
                # commits as slowly as the typing does, so wait for the field
                # to actually empty before typing again; a clear that never
                # lands fails here instead of letting the retry append to the
                # leftover text and pass on the concatenation.
                xdotool key --delay 60 ctrl+a
                xdotool key --delay 60 BackSpace
                cleared="$(date +%s)"
                while :; do
                    sleep 0.25
                    ink="$(composer_ink)"
                    [ "${ink:-0}" -lt 60 ] && break
                    [ $(( $(date +%s) - cleared )) -ge 10 ] && fail "the composer would not clear before the retry ($ink dark pixels 10 s after ctrl+a, BackSpace)"
                done
            fi
            click_at "$COMPOSER_X" "$COMPOSER_Y"
            sleep 0.4
            type_text "$1"
            # ~6.4 s for eleven keys on the slow governor: poll up to 15 s.
            started="$(date +%s)"
            ink=0
            while :; do
                sleep 0.25
                ink="$(composer_ink)"
                [ "${ink:-0}" -ge 60 ] && return 0
                [ $(( $(date +%s) - started )) -ge 15 ] && break
            done
            attempt=$((attempt + 1))
            [ "$attempt" -ge 3 ] && fail "typing into the composer left it empty ($ink dark pixels where the text should be)"
            echo "visual-check: typing missed ($ink), retrying" >&2
        done
    }

    case "$STATE" in
        probe)
            # The first step of every run: does the window take real input at
            # all? Three gestures a user makes, each measured in changed PNG
            # bytes. Zero means the click never reached the app — the smoke
            # steps can then pass for the wrong reason (identical frames), so
            # this fails the run before anything is captured.
            # The Settings sheet is a modal on a scrim, so it goes last: once it
            # is open nothing behind it takes a click.
            import -window "$WIN" "$OUT/.probe-a.png" || fail "could not capture the probe baseline"

            type_into_composer "hello"
            sleep 0.7
            import -window "$WIN" "$OUT/.probe-b.png" || fail "could not capture after typing"
            type_bytes="$(changed_bytes "$OUT/.probe-a.png" "$OUT/.probe-b.png")"
            echo "composer-type:  $type_bytes bytes changed"

            xdotool mousemove "$THEME_X" "$THEME_Y"
            sleep 0.4
            xdotool click 1
            sleep 2
            import -window "$WIN" "$OUT/.probe-c.png" || fail "could not capture after the theme click"
            theme_bytes="$(changed_bytes "$OUT/.probe-b.png" "$OUT/.probe-c.png")"
            echo "theme-click:    $theme_bytes bytes changed"

            xdotool mousemove "$SETTINGS_X" "$SETTINGS_Y"
            sleep 0.4
            xdotool mousedown 1
            sleep 0.15
            xdotool mouseup 1
            sleep 2
            import -window "$WIN" "$OUT/.probe-d.png" || fail "could not capture after the Settings click"
            settings_bytes="$(changed_bytes "$OUT/.probe-c.png" "$OUT/.probe-d.png")"
            echo "settings-click: $settings_bytes bytes changed"

            rm -f "$OUT/.probe-a.png" "$OUT/.probe-b.png" "$OUT/.probe-c.png" \
                "$OUT/.probe-d.png"
            [ "$settings_bytes" -gt 0 ] || fail "the Settings click changed nothing — the window is not taking pointer input"
            [ "$theme_bytes" -gt 0 ] || fail "the theme click changed nothing — the window is not taking pointer input"
            [ "$type_bytes" -gt 0 ] || fail "typing in the composer changed nothing — text input or focus is broken"
            echo "visual-check: probe: the window takes pointer and keyboard input"
            ;;
        shrink)
            # Wide and settled first, then resized: the right cluster and the
            # inspector must survive a live resize, not only a launch at size.
            xdotool windowsize "$WIN" 1100 760
            wait_stable 12
            shot shrink
            ;;
        smoke)
            # The settled chat frame is the baseline; it is not published (it
            # is `chat.png`), so a dot file keeps it out of the frame set.
            import -window "$WIN" "$OUT/.smoke-start.png" || fail "could not capture the start frame"
            LAST_HASH="$(md5sum "$OUT/.smoke-start.png" | cut -d' ' -f1)"

            # 1. click into the composer and type: the field takes the text and
            #    the Send button comes alive
            type_into_composer "a 30 mm cube"
            step smoke-1-typed

            # 2. Send (a real click on the button, not the Return key: the key
            #    only works when the field still holds focus) sends the turn.
            # The draft leaving the composer (send_wait) is the proof the turn
            # went out; the frame itself is mid-turn by design (the sending
            # indicator animates), so there is no quiet poll here.
            send_wait
            sleep 1.5
            step smoke-2-sent

            # 3. the offline demo turn finishes: reply, model, artifacts. The
            #    turn's indicator animates until it does, so the frame is taken
            #    once the window has gone quiet (two identical polls); on a fast
            #    machine that is still the 6 s this used to sleep.
            sleep 6
            wait_quiet 30 || fail "the demo turn was still moving 30 s after Send"
            sleep 1
            step smoke-3-reply

            # 3b. the transcript's follow timer runs a few seconds behind the
            #     reply; a crash there (it has happened: a bad unsafeBitCast in
            #     TranscriptScroll.pin) would otherwise slip past a frame that
            #     was already captured. Outlive the timer, then look again.
            sleep 6
            alive "6 s after the reply — the transcript follow timer has run"
            echo "visual-check: still alive 6 s after the reply"

            # 4. the Settings sheet opens from the sidebar footer
            click_wait "$SETTINGS_X" "$SETTINGS_Y" "the Settings click"
            wait_quiet 6
            sleep 1.2
            step smoke-4-settings

            # 5. Save acknowledges in the sheet footer (`Saved`), then closes.
            #    The frame is polled for, not timed: see save_shot.
            BEFORE_HASH="$LAST_HASH"
            save_shot smoke-5-saved "$OUT/smoke-4-settings.png"
            [ "$LAST_HASH" != "$BEFORE_HASH" ] || fail "step smoke-5-saved changed nothing"
            # The baseline frame is a dot file so it never joins the published
            # set; it must not outlive the run either — the staleness gate
            # counts every *.png in the folder, dot files included.
            rm -f "$OUT/.smoke-start.png"
            ;;
        i-theme)
            # Clicking the theme toggle really switches the window to dark.
            click_wait "$THEME_X" "$THEME_Y" "the theme click"
            wait_quiet 6
            sleep 1.5
            shot i-theme
            ;;
        i-typed)
            # Text typed into the composer shows up in the field.
            type_into_composer "a 30 mm cube"
            shot i-typed
            ;;
        i-send)
            # Type, click Send: the turn goes out and is answered by the demo
            # provider, so the reply and the built model follow.
            type_into_composer "a 30 mm cube"
            # send_wait proves the draft was consumed (the turn went out); the
            # frame is mid-turn by design (the indicator animates), so there is
            # no quiet poll here.
            send_wait
            sleep 1.5
            shot i-send
            ;;
        i-suggestion)
            # Clicking the first suggestion card fills the composer.
            click_wait "$SUGGESTION_X" "$SUGGESTION_Y" "the suggestion click"
            wait_quiet 6
            sleep 1.0
            shot i-suggestion
            ;;
        i-copy)
            # Copy in the code-card header acknowledges with `Copied` for about a
            # second (measured: painted +0.3 s after the click, gone by +1.05 s).
            # `sleep 0.5` was a coin toss against that and once published a
            # plain `Copy` frame as the ack. This poll is semantic, not "the
            # crop changed": `Copied` is the wider label, so its light pixels
            # reach the 13-px band left of the plain label (copy_ack_ink), which
            # `Copy`, the hover and the pressed frame never do (0 there). Three
            # outcomes as in `save_shot`, told apart in the message; no ack fails.
            # The baseline is the button's crop, settled: the crop has no caret,
            # so "two identical reads a second apart" means something here — the
            # whole-window poll is useless in this state, because the composer
            # keeps focus and its caret blink returns two identical whole-window
            # polls inside a caret-off window before any paint has landed.
            xdotool windowfocus --sync "$WIN" 2>/dev/null
            xdotool mousemove "$COPY_X" "$COPY_Y"
            sleep 0.4                       # the toolkit sees the pointer
            settled=0
            started="$(date +%s)"
            while :; do
                xwd -id "$WIN" -silent -out "$OUT/.copy.xwd" 2>/dev/null \
                    || fail "could not capture the Copy button before the click"
                convert "$OUT/.copy.xwd" "$OUT/.copy.png"
                convert "$OUT/.copy.png" -crop "$COPY_CROP" +repage -strip \
                    "$OUT/.copy-before-crop.png"
                before_hash="$(md5sum "$OUT/.copy-before-crop.png" | cut -d' ' -f1)"
                sleep 1.0
                xwd -id "$WIN" -silent -out "$OUT/.copy.xwd" 2>/dev/null \
                    || fail "could not capture the Copy button before the click"
                convert "$OUT/.copy.xwd" "$OUT/.copy.png"
                convert "$OUT/.copy.png" -crop "$COPY_CROP" +repage -strip \
                    "$OUT/.copy-crop.png"
                [ "$(md5sum "$OUT/.copy-crop.png" | cut -d' ' -f1)" = "$before_hash" ] \
                    && { settled=1; break; }
                [ $(( $(date +%s) - started )) -ge 6 ] && break
            done
            [ "$settled" = 1 ] || fail "the Copy button's crop never settled before the click"
            click_at "$COPY_X" "$COPY_Y"
            started="$(date +%s)"
            i=0
            caught=0
            ack=0
            while :; do
                i=$((i + 1))
                xwd -id "$WIN" -silent -out "$OUT/.copy.xwd" 2>/dev/null \
                    || fail "could not capture during the Copy acknowledgement"
                convert "$OUT/.copy.xwd" "$OUT/.copy.png"
                ack="$(copy_ack_ink "$OUT/.copy.png")"
                [ "${ack:-0}" -ge 20 ] && { caught=1; break; }
                [ $(( $(date +%s) - started )) -ge 6 ] && break
                sleep 0.02
            done
            [ "$caught" = 1 ] || fail "Copy never showed its acknowledgement — fewer than 20 light pixels in 13x14+482+285 after $i polls over 6 s (last $ack)"
            import -window "$WIN" "$OUT/i-copy.png" 2>/dev/null \
                || fail "could not capture the Copied frame"
            imported="$(copy_ack_ink "$OUT/i-copy.png")"
            if [ "${imported:-0}" -lt 20 ]; then
                # The import was too slow and the ack cleared meanwhile: the
                # poll frame is the acknowledgement, so publish that and say so.
                cp "$OUT/.copy.png" "$OUT/i-copy.png"
                printf 'visual-check: i-copy: Copied painted and seen at poll %d (%s light px in 13x14+482+285); the import missed the ack, so the poll frame is published\n' \
                    "$i" "$ack" >&2
            else
                printf 'visual-check: i-copy: Copied on screen, %d polls after the click (%s light px in 13x14+482+285)\n' \
                    "$i" "$imported" >&2
            fi
            rm -f "$OUT/.copy.xwd" "$OUT/.copy.png" "$OUT/.copy-crop.png" \
                "$OUT/.copy-before.xwd" "$OUT/.copy-before.png" "$OUT/.copy-before-crop.png"
            publish i-copy "$OUT/i-copy.png"
            ;;
        guides-off)
            # The dock's guides toggle on the guides part: the dimension lines go
            # away, the solid stays exactly as it was.
            click_wait "$DOCK_X" "$DOCK_Y" "the guides toggle click"
            wait_quiet 6
            sleep 1.2
            shot guides-off
            ;;
        guides-dark)
            # The same guides part after the theme toggle: clay lines, ink
            # labels on the dark field.
            click_wait "$THEME_X" "$THEME_Y" "the theme click"
            wait_quiet 6
            sleep 1.5
            shot guides-dark
            ;;
        i-dock)
            # The guides toggle in the viewer dock turns the guides off.
            click_wait "$DOCK_X" "$DOCK_Y" "the guides toggle click"
            wait_quiet 6
            sleep 1.2
            shot i-dock
            ;;
        i-export)
            # Export in the viewer header opens the export menu.
            click_wait "$EXPORT_X" "$EXPORT_Y" "the Export click"
            wait_quiet 6
            sleep 1.2
            shot i-export
            ;;
        i-new)
            # + New in the parts panel starts a fresh part.
            click_wait "$NEW_X" "$NEW_Y" "the + New click"
            wait_quiet 6
            sleep 1.2
            shot i-new
            ;;
        i-saved)
            # Settings then Save: the footer reads `Saved` for about a second and
            # the sheet closes on its own, so the frame is polled for (save_shot)
            # rather than timed. Opening the sheet is polled for too.
            click_wait "$SETTINGS_X" "$SETTINGS_Y" "the Settings click"
            wait_quiet 6
            sleep 1.2
            import -window "$WIN" "$OUT/.i-saved-before.png" \
                || fail "could not capture the sheet before Save"
            save_shot i-saved "$OUT/.i-saved-before.png"
            rm -f "$OUT/.i-saved-before.png"
            ;;
        i-cancel)
            # Cancel closes the sheet without saving: the frame comes back
            # byte-identical to the chat view it was opened from.
            click_wait "$SETTINGS_X" "$SETTINGS_Y" "the Settings click"
            wait_quiet 6
            sleep 1.2
            click_wait "$CANCEL_X" "$CANCEL_Y" "the Cancel click"
            wait_quiet 6
            sleep 1.5
            shot i-cancel
            ;;
        narrow)
            # The shell reflows on the width the toolkit reports, which only
            # arrives from a size change after the launch: a window sized once
            # before the marker can still be painted with the wide layout. So
            # nudge the width and let the new layout settle before the capture.
            xdotool windowsize "$WIN" 819 900
            sleep 0.6
            xdotool windowsize "$WIN" 820 900
            wait_stable 15
            shot narrow
            ;;
        1024 | wide1100)
            # The window was already sized before the marker (see the windowsize
            # case above); nothing is driven after it, so the frame is the chat
            # view at that size. They have their own branch so that the fallback
            # below stays a pure "this is a preview the app draws by itself".
            shot "$STATE"
            ;;
        *)
            # Nothing else may fall through: the frames that need a gesture have
            # their branch above, so reaching this line with one of them means
            # the branch went missing. A state that is not a PreviewState cannot
            # be drawn by `--preview` at all — the app would quietly show `chat`.
            is_preview_state "$STATE" \
                || fail "$STATE is not a PreviewState the app draws on its own and has no branch here"
            shot "$STATE"
            ;;
    esac

    alive "at the end of the state"
    kill "$APP" 2>/dev/null
    wait "$APP" 2>/dev/null
    # The poll scratch (`xwd_hash`) must not outlive a clean state either: the
    # gaits walk `.*` as well as `*.png`.
    rm -f "$OUT/.poll.xwd"
    exit 0
fi

# ---------------------------------------------------------------- the launcher

if [ ! -x "$BIN" ]; then
    echo "visual-check: build first (swift build --product pangrupa)" >&2
    exit 1
fi

export GSK_RENDERER=cairo
export NO_AT_BRIDGE=1

# The app keeps its settings.json next to $HOME, not under PANGRUPA_DATA_DIR, so
# a state that clicks Save (`saved`, `i-saved`) would edit the developer's own
# settings. One copy of the real file is kept and put back before every state
# and when the run ends (including on failure), which also means every state
# starts from the same settings.
ORIGINAL_CONFIG="$HOME/.config/pangrupa/settings.json"
CONFIG_STASH="$OUT/.config-orig/settings.json"
if [ -f "$ORIGINAL_CONFIG" ]; then
    mkdir -p "$OUT/.config-orig"
    cp "$ORIGINAL_CONFIG" "$CONFIG_STASH"
fi
reset_config() {
    if [ -f "$CONFIG_STASH" ]; then
        mkdir -p "$(dirname "$ORIGINAL_CONFIG")"
        cp "$CONFIG_STASH" "$ORIGINAL_CONFIG"
    else
        rm -f "$ORIGINAL_CONFIG"
    fi
}
trap reset_config EXIT INT TERM

run_state() {
    rm -f "$OUT/$1.png" "$OUT/$1-"[0-9]*".png"
    reset_config
    PANGRUPA_BIN="$BIN" xvfb-run -a -s "-screen 0 $SCREEN" sh "$0" --inside "$1" "$OUT/.data-$1"
}

# A state that fails on a transient — the paint race in `i-saved`, a frame
# caught between two passes of a resize — is run once more from a fresh
# `--inside` run before the pass is called failed. A retry is never silent: it
# is printed when it happens and listed again at the end of the pass, so the
# provenance of the set reads "one pass, state X re-run once" and not "one
# clean pass".
RETRIED=""
with_retry() {   # $1 state
    run_state "$1" && return 0
    printf 'visual-check: %s failed — retrying the state once from a fresh run\n' "$1" >&2
    run_state "$1" || return 1
    RETRIED="${RETRIED:+$RETRIED }$1"
    printf 'visual-check: %s was re-run once and succeeded — its frame comes from the second run\n' "$1" >&2
    return 0
}

# No two different frames may be byte-identical, except inside a documented
# class: members of one class are the same picture reached two ways, which is
# itself the assertion (an interaction lands on the state the preview draws).
#   chat light i-cancel    the unchanged light chat view
#   dark i-theme           the dark theme, switched by click or by state
#   wide1100 shrink        a launch at 1100x760 and a live resize down to it — the
#                          same layout; the pair is allow-listed here as one picture
#                          (they differ only by the composer caret's blink phase or
#                          sub-pixel AA on the breadcrumb hairline — 17 px in one
#                          column on the 2e264499 pass, 25 px hairline on an earlier
#                          pass, 0 px when the phase matches), never asserted
#                          byte-equal
#   model i-export         the export menu, opened by state or by clicking Export
#   saved i-saved          the `Saved` acknowledgement, ditto by state or click
#   i-typed smoke-1-typed  typing into the composer from the chat preview, by the
#                          `i-typed` state or by `smoke` step 1 — the same action
#                          from the same preview; they differ only by the caret's
#                          blink phase when they differ at all
#   i-send smoke-2-sent    the post-Send state, by the `i-send` state or by `smoke`
#                          step 2: user bubble, reply, built cube; byte-identical
#                          when the indicator/caret phase lines up (seen on the
#                          06:37 pass) and differing only by it otherwise
verify() {
    [ -f "$OUT/.hashes" ] || { echo "visual-check: nothing captured yet" >&2; return 1; }
    awk '{ hash[$2] = $1 }
         END { for (name in hash) print hash[name], name }' "$OUT/.hashes" \
        | sort -k2,2 > "$OUT/.last-hashes"
    awk '
         BEGIN {
             groups = "chat light i-cancel|dark i-theme|wide1100 shrink|model i-export|saved i-saved|i-typed smoke-1-typed|i-send smoke-2-sent"
             count = split(groups, group, "|")
             for (g = 1; g <= count; g++) {
                 members = split(group[g], member, " ")
                 for (m = 1; m <= members; m++) class[member[m]] = g
             }
         }
         { names[$1] = names[$1] " " $2; frames[$1]++ }
         END {
             bad = 0
             for (h in frames) {
                 if (frames[h] < 2) continue
                 n = split(substr(names[h], 2), list, " ")
                 same = 1
                 for (i = 1; i <= n; i++) {
                     if (!(list[i] in class)) { same = 0; break }
                     if (class[list[i]] != class[list[1]]) { same = 0; break }
                 }
                 if (same) continue
                 printf "visual-check: identical frames:%s (%s)\n", names[h], h > "/dev/stderr"
                 bad = 1
             }
             exit bad
         }' "$OUT/.last-hashes" || return 1
}

MODE="${1:-all}"

# Every state this run will take has to be one the harness can produce: a
# PreviewState the app draws from `--preview`, or a frame driven from one
# (`HARNESS_ONLY`). Checked before the build, so a typo costs a second rather
# than a whole pass that publishes a wrong frame.
case "$MODE" in
    verify | help | --help | -h) ;;
    all) check_states $STATES probe ;;
    check | --check)
        # `check` on its own validates the whole list; with arguments it
        # validates exactly those (`visual-check.sh check narrow bogus`).
        # The subshell keeps the parent's argument list intact for the table
        # printed below; check_states' exit code still decides the run.
        if [ $# -gt 1 ]; then check_states $(shift; echo "$@"); else check_states $STATES probe; fi
        ;;
    *) check_states "$MODE" ;;
esac

# A capture from a stale binary is worse than no capture, so every run that
# takes frames builds first, refuses to continue on a red build, and records
# which binary made the frames in `.manifest` (a frame older than the binary
# it claims to come from is the bug this exists to catch).
case "$MODE" in verify | help | --help | -h | check) CAPTURES=0 ;; *) CAPTURES=1 ;; esac
if [ "$CAPTURES" = 1 ]; then
    mkdir -p "$OUT"
    # A full run starts from its own clean set: this script's frames, its hash
    # table and its per-state logs and data dirs go. Other files in the folder
    # (a capture another worker took, notes, extra states of its own) stay.
    if [ "$MODE" = all ]; then
        for state in $STATES probe; do
            rm -f "$OUT/$state.png" "$OUT/$state-"[0-9]*".png"
            rm -rf "$OUT/.data-$state"
            rm -f "$OUT/.log-$state.txt"
        done
        rm -f "$OUT/.hashes" "$OUT/.last-hashes" "$OUT/.manifest"
        # The scratch frames this script writes while it works: one left over
        # from an earlier pass predates the new binary, and the staleness gate
        # counts every *.png in this folder, dot files included.
        rm -f "$OUT/.ack.png" "$OUT/.ack.xwd" "$OUT/.ack-head.png" "$OUT/.ack-head-before.png" \
            "$OUT/.copy.xwd" "$OUT/.copy.png" "$OUT/.copy-crop.png" \
            "$OUT/.copy-before.xwd" "$OUT/.copy-before.png" "$OUT/.copy-before-crop.png" \
            "$OUT/.poll.xwd" \
            "$OUT/.i-saved-before.png" "$OUT/.ink.png" "$OUT/.probe.png" \
            "$OUT"/.probe-*.png "$OUT/.smoke-start.png" "$OUT/.stable.png"
    fi
    if ! (cd "$ROOT" && timeout 300 swift build) > "$OUT/.build.txt" 2>&1 \
        || ! grep -q 'Build complete!' "$OUT/.build.txt"; then
        echo "visual-check: swift build failed — nothing was captured" >&2
        tail -25 "$OUT/.build.txt" >&2
        exit 1
    fi
    grep -m1 'Build complete!' "$OUT/.build.txt"
    BUILT_MD5="$(md5sum "$BIN" | cut -d' ' -f1)"
    BUILT_AT="$(ls -l --time-style=long-iso "$BIN" | awk '{print $6, $7}')"
    # Shoot every frame from a snapshot of that binary. SwiftPM rebuilds in
    # place, and a pass that reads .build/debug/pangrupa directly can end up
    # with half its frames from a newer build; the snapshot cannot change under
    # the pass. The resource bundles the binary looks for next to itself come
    # along, because that is where Bundle.module finds them.
    SNAP="$OUT/.bin"
    rm -rf "$SNAP"
    mkdir -p "$SNAP"
    cp "$BIN" "$SNAP/pangrupa"
    for bundle in "$ROOT"/.build/debug/*.bundle; do
        [ -d "$bundle" ] && cp -r "$bundle" "$SNAP/"
    done
    BIN="$SNAP/pangrupa"
    BIN_MD5="$(md5sum "$BIN" | cut -d' ' -f1)"
    [ "$BIN_MD5" = "$BUILT_MD5" ] || {
        echo "visual-check: the snapshot of the binary does not match the build" >&2
        exit 1
    }
    {
        printf 'when      %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        printf 'binary    %s\n' "$BIN_MD5"
        printf 'built     %s\n' "$BUILT_AT"
        printf 'shot_from %s\n' "$SNAP/pangrupa"
        newer="$(find "$ROOT/Sources" "$ROOT/Package.swift" -type f -newer "$SNAP/pangrupa" 2>/dev/null | head -5 | tr '\n' ' ')"
        printf 'newer     %s\n' "${newer:-none}"
    } > "$OUT/.manifest"
    cat "$OUT/.manifest"
fi

# The snapshot must be the same binary at the end of the pass as at the start,
# and the workspace binary is recorded beside it: a rebuild during the pass is
# fine for the set (the frames come from the snapshot) but the manifest says so.
check_binary() {
    [ "$(md5sum "$BIN" | cut -d' ' -f1)" = "$BIN_MD5" ] || {
        echo "visual-check: the snapshot changed during the capture — rerun" >&2
        exit 1
    }
    now_md5="$(md5sum "$ROOT/.build/debug/pangrupa" | cut -d' ' -f1)"
    printf 'done      %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$OUT/.manifest"
    printf 'workspace %s\n' "$now_md5" >> "$OUT/.manifest"
    # Every frame the pass published, by name and hash, in capture order; the
    # PNG's own mtime is the moment it was taken. `verify` reads the same table.
    if [ -f "$OUT/.hashes" ]; then
        printf 'frames    %s\n' "$(wc -l < "$OUT/.hashes" | tr -d ' ')" >> "$OUT/.manifest"
        while read -r hash name; do
            printf 'frame     %s  %s\n' "$name" "$hash"
        done < "$OUT/.hashes" >> "$OUT/.manifest"
    fi
    if [ "$now_md5" != "$BIN_MD5" ]; then
        printf 'note      the workspace binary was rebuilt during the pass; every frame came from the snapshot above\n' >> "$OUT/.manifest"
    fi
}

case "$MODE" in
    check | --check)
        # The preflight alone: is every state in STATES one the harness can
        # produce, and what is the app asked for to draw it? No build, no window.
        # With arguments, only those states are checked and listed.
        if [ $# -gt 1 ]; then
            shift
            check_list="$*"
        else
            check_list="$STATES probe"
        fi
        printf 'visual-check: %s state(s), every one producible — state -> --preview\n' \
            "$(printf '%s\n' $check_list | wc -l | tr -d ' ')"
        for state in $check_list; do
            printf '  %-12s -> %s\n' "$state" "$(preview_for "$state")"
        done
        ;;
    help | --help | -h)
        awk 'NR > 1 { if (/^set -u/) exit; sub(/^# ?/, ""); print }' "$0"
        printf '\npreviews the app declares (Sources/pangrupa/DemoSupport.swift):\n  %s\n' \
            "$PREVIEW_STATES"
        printf 'frames this harness drives from one of those:\n  %s\n' "$HARNESS_ONLY"
        printf 'state -> --preview:\n'
        for state in $STATES probe; do
            printf '  %-12s -> %s\n' "$state" "$(preview_for "$state")"
        done
        ;;
    verify)
        verify || exit 1
        printf 'visual-check: %s frames in %s, all distinct\n' \
            "$(wc -l < "$OUT/.last-hashes" | tr -d ' ')" "$OUT"
        ;;
    all)
        # Print what is about to be captured and what the app is asked for, so
        # the log itself says which preview each frame came from.
        printf 'visual-check: %s states in %s — state -> --preview\n' \
            "$(printf '%s\n' $STATES | wc -l | tr -d ' ')" "$OUT"
        for state in $STATES; do
            printf '  %-12s -> %s\n' "$state" "$(preview_for "$state")"
        done
        # Real input first: on a window that ignores clicks the smoke steps
        # would "pass" by producing identical frames, so the probe gates them.
        with_retry probe || exit 1
        for state in $STATES; do
            [ "$state" = smoke ] && continue
            with_retry "$state" || exit 1
        done
        verify || exit 1
        printf 'visual-check: %s frames in %s, all distinct\n' \
            "$(wc -l < "$OUT/.last-hashes" | tr -d ' ')" "$OUT"
        # The smoke run is the interaction evidence. It goes last so a click
        # that misses cannot hide the state frames, and the whole set is
        # verified again so a smoke frame cannot duplicate a state frame.
        with_retry smoke || exit 1
        verify || exit 1
        check_binary
        printf 'visual-check: %s frames in %s, all distinct (incl. smoke)\n' \
            "$(wc -l < "$OUT/.last-hashes" | tr -d ' ')" "$OUT"
        if [ -n "$RETRIED" ]; then
            printf 'visual-check: one pass, with these states re-run once after a transient failure:%s\n' " $RETRIED"
        else
            printf 'visual-check: one pass, no state needed a retry\n'
        fi
        ;;
    *)
        case " $STATES probe " in
            *" $MODE "*) ;;
            *)
                echo "visual-check: unknown state '$MODE'" >&2
                echo "usage: $0 [$(printf '%s' "$STATES" | tr ' ' '|') | all | verify]" >&2
                echo "  previews the app declares (Sources/pangrupa/DemoSupport.swift): $PREVIEW_STATES" >&2
                echo "  frames driven from one of those: $HARNESS_ONLY" >&2
                echo "  state -> --preview: $MODE -> $(preview_for "$MODE")" >&2
                exit 2
                ;;
        esac
        # Drop this state's old rows so a stale hash cannot mask a duplicate.
        [ -f "$OUT/.hashes" ] || : > "$OUT/.hashes"
        awk -v s="$MODE" '$2 != s && index($2, s "-") != 1' "$OUT/.hashes" > "$OUT/.hashes.tmp"
        mv "$OUT/.hashes.tmp" "$OUT/.hashes"
        run_state "$MODE" || exit 1
        check_binary
        ;;
esac
