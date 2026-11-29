#!/bin/bash
# Checks the theme picker in Shore's settings window, and that it leaves the dock alone.
#
#   CHECKS=test/themes.sh test/headless.sh
#
# Sourced by headless-inner.sh, which provides eval_js, $UUID, $ROOT and $WORK.
# Opens the settings window in the nested shell, switches themes, light or dark and the
# accent, and compares the window's colors with what the shared kit says they should be.
# Screenshots go to $WORK/shots.
SHOTS="${SHOTS:-$WORK/shots}"
mkdir -p "$SHOTS"
export GSETTINGS_SCHEMA_DIR="$ROOT/$UUID/schemas"
export WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland
DM=org.gnome.shell.extensions.shore
DOCK="Main.uiGroup.get_children().find(a=>a.name==='dashtodockContainer')"
EXT="Main.extensionManager.lookup('$UUID').stateObj"
FAILS=0

ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }
result() { sed -n "s/^(true, '\(.*\)')$/\1/p" | tr -d '"'; }
preset() { gjs -m "$ROOT/test/preset.mjs" "$@"; sleep 2.5; }
set_() { gsettings set "$DM" "$1" "$2"; sleep 1.5; }   # leaves time for two painted frames
shot() {
    timeout 15 gdbus call --session --dest org.gnome.Shell.Screenshot --object-path /org/gnome/Shell/Screenshot \
        --method org.gnome.Shell.Screenshot.Screenshot false false "$SHOTS/$1.png" > /dev/null 2>&1
}

# What the dock looks like right now, and how many stylesheets Shore has written for it.
dock_look() {
    eval_js "(() => { const d=$DOCK; const n=d.dash._background.get_theme_node(); const c=n.get_background_color();
        return [d.style_class, c.red, c.green, c.blue, c.alpha, n.get_border_radius(0), d.width, d.height].join(' '); })()" | result
}
css_count() { eval_js "$EXT._cssSerial" | result; }

# The window, accent and dark-window colors the kit gives the current choice (light desktop).
expected() {
    cat > "$WORK/expected.js" <<EOF
import Gio from 'gi://Gio';
import {palette} from 'file://$ROOT/$UUID/sedge/themes.js';
const s = new Gio.Settings({schema_id: '$DM'});
const state = {theme: s.get_string('theme'), scheme: s.get_string('scheme'), accent: s.get_string('accent')};
const [pal] = palette(state, false);
print([pal.window_bg, pal.accent_bg].join(' '));
EOF
    gjs -m "$WORK/expected.js"
}

# "x y w h" of the settings window.
window_rect() {
    eval_js "(() => { const w = global.display.list_all_windows().find(w => w.title === 'Shore');
        if (!w) return 'none'; const r = w.get_frame_rect(); return [r.x, r.y, r.width, r.height].join(' '); })()" | result
}

# The most common colors inside the settings window in a screenshot: "#rrggbb:share ..."
colors_in() {
    python3 - "$SHOTS/$1.png" $RECT <<'EOF'
import sys
from collections import Counter
from PIL import Image
path, x, y, w, h = sys.argv[1], *map(int, sys.argv[2:6])
img = Image.open(path).convert('RGB').crop((x, y, x + w, y + h))
counts = Counter(img.getdata())
total = sum(counts.values())
print(' '.join('#%02x%02x%02x:%.2f' % (*c, n / total) for c, n in counts.most_common(3)))
EOF
}

# Pixels of exactly one color inside the settings window.
count_color() {
    python3 - "$SHOTS/$1.png" "$2" $RECT <<'EOF'
import sys
from PIL import Image
path, hexc, x, y, w, h = sys.argv[1], sys.argv[2], *map(int, sys.argv[3:7])
want = tuple(int(hexc[i:i + 2], 16) for i in (1, 3, 5))
img = Image.open(path).convert('RGB').crop((x, y, x + w, y + h))
print(sum(1 for p in img.getdata() if p == want))
EOF
}

# Checks the window background is the theme's window color.
check_window() {
    local name=$1 want got top
    shot "$name"
    want=$(expected | cut -d' ' -f1)
    top=$(colors_in "$name")
    got=${top%%:*}
    if [ "$got" = "$want" ]; then ok "$name: window $got (top colors $top)"; else bad "$name: wanted window $want, top colors $top"; fi
}

echo "##### theme picker"
preset floating
LOOK0=$(dock_look)
CSS0=$(css_count)
echo "dock before: $LOOK0 (stylesheets written: $CSS0)"

(timeout 150 gnome-extensions prefs "$UUID" > "$WORK/prefs.log" 2>&1 &)
for _ in $(seq 1 20); do [ "$(window_rect)" != none ] && break; sleep 0.5; done
sleep 3
eval_js "(() => { const w = global.display.list_all_windows().find(w => w.title === 'Shore'); w.move_resize_frame(false, 240, 0, 800, 790); return 1; })()" > /dev/null
sleep 1.5
RECT=$(window_rect)
echo "settings window: $RECT"
[ "$RECT" != none ] || bad "the settings window did not open"

# Scroll the Presets page to its end, where the Appearance group is: click the empty
# margin left of the groups so the window has focus, then turn the wheel.
eval_js "(() => { const C=imports.gi.Clutter; const d = globalThis.__tdev = C.get_default_backend().get_default_seat().create_virtual_device(C.InputDeviceType.POINTER_DEVICE);
    d.notify_absolute_motion(global.get_current_time(), 262, 560);
    d.notify_button(global.get_current_time(), C.BUTTON_PRIMARY, C.ButtonState.PRESSED);
    d.notify_button(global.get_current_time(), C.BUTTON_PRIMARY, C.ButtonState.RELEASED);
    return 1; })()" > /dev/null
sleep 1
for _ in 1 2 3 4; do
    eval_js "(() => { const C=imports.gi.Clutter; for (let i = 0; i < 10; i++) globalThis.__tdev.notify_discrete_scroll(global.get_current_time(), C.ScrollDirection.DOWN, C.ScrollSource.WHEEL); return 1; })()" > /dev/null
    sleep 0.5
done
sleep 1.5

check_window sedge-default
set_ theme ember
check_window ember
set_ theme sky
check_window sky
set_ theme sedge
set_ scheme dark
check_window sedge-dark
set_ scheme system

# A custom accent: the selected swatch's ring and the window's accent take it.
shot accent-before
BEFORE=$(count_color accent-before '#c0392b')
set_ accent "'#c0392b'"
shot accent
AFTER=$(count_color accent '#c0392b')
[ "$(expected | cut -d' ' -f2)" = '#c0392b' ] || bad "the kit did not take the custom accent"
if [ "$AFTER" -gt $((BEFORE + 100)) ]; then ok "custom accent shows: $BEFORE -> $AFTER pixels of #c0392b"
else bad "custom accent: $BEFORE -> $AFTER pixels of #c0392b"; fi

# The dock stays as its preset made it.
LOOK1=$(dock_look)
CSS1=$(css_count)
[ "$LOOK1" = "$LOOK0" ] && ok "dock unchanged: $LOOK1" || bad "dock changed: '$LOOK0' -> '$LOOK1'"
[ "$CSS1" = "$CSS0" ] && ok "no new dock stylesheet for theme changes ($CSS1)" || bad "dock stylesheet rewritten: $CSS0 -> $CSS1"

# Presets, Reset and saved presets leave the theme alone.
set_ theme moss
preset taskbar
[ "$(gsettings get $DM theme)" = "'moss'" ] && [ "$(gsettings get $DM accent)" = "'#c0392b'" ] \
    && ok "applying a preset keeps the theme and accent" || bad "a preset changed the theme: $(gsettings get $DM theme) $(gsettings get $DM accent)"
cat > "$WORK/snapshot.js" <<EOF
import Gio from 'gi://Gio';
import {snapshot} from 'file://$ROOT/$UUID/model.js';
const s = new Gio.Settings({schema_id: '$DM'});
print(['theme', 'scheme', 'accent'].filter(k => k in snapshot(s)).join(',') || 'none');
EOF
LEAK=$(gjs -m "$WORK/snapshot.js")
[ "$LEAK" = none ] && ok "saved presets don't include the theme" || bad "saved presets include: $LEAK"
check_window moss-after-preset

gsettings reset "$DM" theme; gsettings reset "$DM" accent; sleep 1.5
eval_js "global.display.list_all_windows().find(w => w.title === 'Shore')?.delete(global.get_current_time())" > /dev/null
sleep 2

ERRS=$(grep -c -E 'JS ERROR|JS WARNING|Gjs-CRITICAL|shore.*(Error|error)' "$LOG" "$WORK/prefs.log" | awk -F: '{s+=$2} END {print s}')
echo "errors in the shell and settings logs: $ERRS"
[ "$ERRS" -eq 0 ] || grep -h -E 'JS ERROR|JS WARNING|Gjs-CRITICAL|shore.*(Error|error)' "$LOG" "$WORK/prefs.log" | head -20
[ "$FAILS" -eq 0 ] && [ "$ERRS" -eq 0 ] && echo "ALL PASSED" || echo "$FAILS check(s) failed"
