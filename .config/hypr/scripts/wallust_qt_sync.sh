#!/usr/bin/env bash
# Sync Papirus folder SVGs with Wallust and trigger live hot-reload in running Qt6/Qt5 apps (PCManFM-Qt, portals).
set -euo pipefail

ICONS_ROOT="$HOME/.local/share/icons"
ICON_MAIN="$ICONS_ROOT/Wallust-Papirus"
CACHE_DIR="$HOME/.cache/wallust_folders_v2"
QT6_DIR="$HOME/.config/qt6ct"
QT5_DIR="$HOME/.config/qt5ct"
QT_COLORS="$QT6_DIR/colors/Wallust.conf"
HYPR_COLORS="$HOME/.config/hypr/wallust/wallust-hyprland.conf"

LOCK_FILE="/tmp/wallust_qt_sync.lock"
exec 9>"$LOCK_FILE"
flock 9

BASE_DIR=""
for cand in "/usr/share/icons/Papirus-Dark" "/usr/share/icons/Papirus" "$HOME/.local/share/icons/Papirus-Dark"; do
  if [[ -d "$cand" ]]; then
    BASE_DIR="$cand"
    break
  fi
done

mkdir -p "$ICON_MAIN" "$CACHE_DIR"

write_index_theme() {
  local dir="$1"
  local name="$2"
  mkdir -p "$dir"
  cat > "$dir/index.theme" <<EOF
[Icon Theme]
Name=$name
Comment=Papirus-Dark with dynamic Wallust folder accents
Inherits=Papirus-Dark,Papirus,Flat-Remix-Blue-Dark,Adwaita,hicolor
Directories=places/16,places/22,places/24,places/32,places/48,places/64
ScaledDirectories=places/16@2x,places/22@2x,places/24@2x,places/32@2x,places/48@2x,places/64@2x

[places/16]
Size=16
Context=Places
Type=Fixed

[places/22]
Size=22
Context=Places
Type=Fixed

[places/24]
Size=24
Context=Places
Type=Fixed

[places/32]
Size=32
Context=Places
Type=Fixed

[places/48]
Size=48
Context=Places
Type=Fixed

[places/64]
Size=64
Context=Places
Type=Fixed

[places/16@2x]
Size=16
Scale=2
Context=Places
Type=Fixed

[places/22@2x]
Size=22
Scale=2
Context=Places
Type=Fixed

[places/24@2x]
Size=24
Scale=2
Context=Places
Type=Fixed

[places/32@2x]
Size=32
Scale=2
Context=Places
Type=Fixed

[places/48@2x]
Size=48
Scale=2
Context=Places
Type=Fixed

[places/64@2x]
Size=64
Scale=2
Context=Places
Type=Fixed
EOF
}

[[ -f "$ICON_MAIN/index.theme" ]] || write_index_theme "$ICON_MAIN" "Wallust-Papirus"
[[ -f "$ICONS_ROOT/Wallust-Papirus-A/index.theme" ]] || write_index_theme "$ICONS_ROOT/Wallust-Papirus-A" "Wallust-Papirus-A"
[[ -f "$ICONS_ROOT/Wallust-Papirus-B/index.theme" ]] || write_index_theme "$ICONS_ROOT/Wallust-Papirus-B" "Wallust-Papirus-B"

accent_hex=""
if [[ -f "$HYPR_COLORS" ]]; then
  accent_hex=$(awk -F'[()]' '/^\$color12[ \t]*=/{print $2; exit}' "$HYPR_COLORS" | tr -cd '0-9a-fA-F' | head -c 6)
fi
if [[ ${#accent_hex} -ne 6 && -f "$QT_COLORS" ]]; then
  accent_hex=$(awk -F'#' '/^active_colors=/{print $14; exit}' "$QT_COLORS" | tr -cd '0-9a-fA-F' | tail -c 6)
fi

if [[ -n "$BASE_DIR" && ${#accent_hex} -eq 6 ]]; then
  STAMP_FILE="$ICON_MAIN/.current_accent_v2"
  cur_stamp=""
  [[ -f "$STAMP_FILE" ]] && cur_stamp=$(cat "$STAMP_FILE" 2>/dev/null || true)

  if [[ "$cur_stamp" != "$accent_hex" || ! -L "$ICONS_ROOT/Wallust-Papirus-A/places/24" || ! -L "$ICONS_ROOT/Wallust-Papirus-B/places/24" ]]; then
    python3 - "$BASE_DIR" "$CACHE_DIR" "$accent_hex" "$ICON_MAIN" "$ICONS_ROOT/Wallust-Papirus-A" "$ICONS_ROOT/Wallust-Papirus-B" <<'PY'
import os, shutil, sys

base_dir, cache_dir, acc = sys.argv[1:4]
targets = sys.argv[4:]
r = int(acc[0:2], 16)
g = int(acc[2:4], 16)
b = int(acc[4:6], 16)

back = f"#{max(0, int(r * 0.74)):02x}{max(0, int(g * 0.74)):02x}{max(0, int(b * 0.74)):02x}"
front = f"#{acc.lower()}"
light = f"#{min(255, int(r + (255 - r) * 0.16)):02x}{min(255, int(g + (255 - g) * 0.16)):02x}{min(255, int(b + (255 - b) * 0.16)):02x}"
lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
glyph = "#16181d" if lum > 0.46 else "#e4e6eb"

cached = os.path.join(cache_dir, acc.lower())
sizes = ("16x16", "22x22", "24x24", "32x32", "48x48", "64x64")

if not os.path.isdir(cached):
    tmp = cached + f".tmp.{os.getpid()}"
    os.makedirs(tmp, exist_ok=True)
    for sz in sizes:
        short = sz.split("x")[0]
        src_places = os.path.join(base_dir, sz, "places")
        if not os.path.isdir(src_places):
            src_places = os.path.join(base_dir, "places", short)
        if not os.path.isdir(src_places):
            continue
        dst_places = os.path.join(tmp, "places", short)
        os.makedirs(dst_places, exist_ok=True)
        for name in os.listdir(src_places):
            if not name.endswith(".svg"):
                continue
            if not (name.startswith("folder") or name.startswith("user-") or name == "inode-directory.svg"):
                continue
            src_f = os.path.join(src_places, name)
            dst_f = os.path.join(dst_places, name)
            if os.path.islink(src_f):
                os.symlink(os.readlink(src_f), dst_f)
                continue
            with open(src_f, "r", encoding="utf-8", errors="ignore") as f:
                svg = f.read()
            for old, new in (
                ("#5294e2", front), ("#5294E2", front),
                ("#4877b1", back),  ("#4877B1", back),
                ("#57b8ec", light), ("#57B8EC", light),
                ("#3a87e5", front), ("#3A87E5", front),
                ("#93c0ea", light), ("#93C0EA", light),
                ("#1d344f", glyph), ("#1D344F", glyph),
                ("#106796", back),  ("#147eb8", front),
                ("#e4e4e4", "#d8dce6"),
                ("color:#dfdfdf", f"color:{front}"),
            ):
                svg = svg.replace(old, new)
            with open(dst_f, "w", encoding="utf-8") as f:
                f.write(svg)
    os.replace(tmp, cached)

hi_map = {
    "16": "32",
    "22": "48",
    "24": "48",
    "32": "64",
    "48": "64",
    "64": "64",
}

def link_dir(src, dst):
    if not os.path.isdir(src):
        return
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    tmp_link = dst + f".tmp.{os.getpid()}"
    if os.path.lexists(tmp_link):
        os.unlink(tmp_link)
    os.symlink(src, tmp_link)
    if os.path.isdir(dst) and not os.path.islink(dst):
        shutil.rmtree(dst)
    os.replace(tmp_link, dst)

for icon_dir in targets:
    for short in ("16", "22", "24", "32", "48", "64"):
        link_dir(os.path.join(cached, "places", short), os.path.join(icon_dir, "places", short))
        link_dir(os.path.join(cached, "places", hi_map[short]), os.path.join(icon_dir, "places", f"{short}@2x"))
PY

    printf '%s\n' "$accent_hex" > "$STAMP_FILE"
    rm -f "$ICONS_ROOT/Wallust-Papirus-A/icon-theme.cache" "$ICONS_ROOT/Wallust-Papirus-B/icon-theme.cache" 2>/dev/null || true
    cache_updated=1
  fi
fi

# Toggle active icon_theme between Wallust-Papirus-A and Wallust-Papirus-B and atomically
# replace qt6ct.conf / qt5ct.conf so QFileSystemWatcher::directoryChanged reloads running Qt apps live!
cur_icon_theme=$(awk -F'=' '/^icon_theme=/{print $2; exit}' "$QT6_DIR/qt6ct.conf" 2>/dev/null || true)
if [[ "$cur_icon_theme" == "Wallust-Papirus-A" ]]; then
  next_icon_theme="Wallust-Papirus-B"
else
  next_icon_theme="Wallust-Papirus-A"
fi

for conf_pair in "$QT6_DIR/qt6ct.conf" "$QT5_DIR/qt5ct.conf"; do
  [[ -f "$conf_pair" ]] || continue
  tmp_conf="${conf_pair}.tmp.$$"
  awk -v nt="$next_icon_theme" '
    /^icon_theme=/ { print "icon_theme=" nt; next }
    { print }
  ' "$conf_pair" > "$tmp_conf"
  mv -f "$tmp_conf" "$conf_pair"
done

# Refresh GTK icon cache asynchronously after Qt hot-reload has already been signaled
if [[ "${cache_updated:-0}" -eq 1 ]]; then
  (
    gtk-update-icon-cache -f -t "$ICON_MAIN" >/dev/null 2>&1 || true
  ) >/dev/null 2>&1 &
fi
