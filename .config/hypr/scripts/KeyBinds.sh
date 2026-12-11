#!/usr/bin/env bash
# Author: Fioren (@Leshoraa)
# Structured, live-synced Hyprland Keybinds Cheat Sheet (Rofi + Fio.rasi)

# Toggle: if rofi is already open, close it and exit
if pgrep -x rofi > /dev/null; then
  pkill -x rofi
  exit 0
fi

rofi_theme="$HOME/.config/rofi/config-keybinds.rasi"
colors_file="$HOME/.config/rofi/wallust/colors-rofi.rasi"

mapfile -t output < <(python3 - "$colors_file" << 'PYEOF'
import html
import json
import os
import re
import subprocess
import sys

colors_path = sys.argv[1]
fg_color = "#DBDCDE"
accent_color = "#959798"

if os.path.isfile(colors_path):
    with open(colors_path, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    m_fg = re.search(r"^\s*foreground\s*:\s*(#[0-9a-fA-F]{6})", text, re.M)
    m_ac = re.search(r"^\s*color12\s*:\s*(#[0-9a-fA-F]{6})", text, re.M)
    if m_fg:
        fg_color = m_fg.group(1)
    if m_ac:
        accent_color = m_ac.group(1)

raw_binds = json.loads(subprocess.check_output(["hyprctl", "binds", "-j"], text=True))

MODS = [
    (64, "SUPER"),
    (4,  "CTRL"),
    (8,  "ALT"),
    (1,  "SHIFT"),
]

KEY_ALIASES = {
    "Return": "Enter",
    "SPACE": "Space",
    "space": "Space",
    "tab": "Tab",
    "Tab": "Tab",
    "Delete": "Del",
    "left": "←",
    "right": "→",
    "up": "↑",
    "down": "↓",
    "bracketleft": "[",
    "bracketright": "]",
    "period": ".",
    "comma": ",",
    "mouse:272": "LMB",
    "mouse:273": "RMB",
    "mouse:274": "MMB",
    "mouse_down": "Scroll ↓",
    "mouse_up": "Scroll ↑",
    "XF86AudioRaiseVolume": "Vol +",
    "XF86AudioLowerVolume": "Vol -",
    "XF86AudioMute": "Mute",
    "XF86AudioMicMute": "Mic Mute",
    "XF86AudioPlay": "Media Play",
    "XF86AudioPause": "Media Pause",
    "XF86MediaPlayPause": "Play/Pause",
    "XF86AudioNext": "Next Track",
    "XF86AudioPrev": "Prev Track",
    "XF86AudioStop": "Media Stop",
    "XF86MonBrightnessUp": "Bright +",
    "XF86MonBrightnessDown": "Bright -",
    "XF86KbdBrightnessUp": "Kbd Bright +",
    "XF86KbdBrightnessDown": "Kbd Bright -",
    "XF86TouchpadToggle": "Touchpad",
    "XF86Display": "Display",
    "XF86Sleep": "Sleep",
    "XF86PowerOff": "Power",
    "XF86Rfkill": "Airplane",
    "XF86Launch1": "ROG Key",
    "XF86Launch3": "Kbd RGB",
    "XF86Launch4": "Fan Profile",
    "SHIFT_L": "Shift",
    "ALT_L": "Alt",
}

CATEGORIES = [
    ("Apps",      "󰀻"),
    ("Window",    ""),
    ("Workspace", "󰖲"),
    ("Overview",  "󰕰"),
    ("Screen",    "󰹑"),
    ("Theme",     "󰏘"),
    ("System",    "󰒓"),
    ("Hardware",  "󰌌"),
]
CAT_ORDER = {name: idx for idx, (name, _) in enumerate(CATEGORIES)}
CAT_ICON = {name: icon for name, icon in CATEGORIES}

def categorize(combo: str, desc: str) -> str:
    d = desc.lower()
    c = combo.lower()

    if any(k in d for k in ("orbital", "overview", "spatial", "navigate left", "navigate right", "navigate up", "navigate down", "arrange canvas")):
        return "Overview"
    if any(k in d for k in ("screenshot", "ocr", "recorder", "drawing")):
        return "Screen"
    if any(k in d for k in ("wallpaper", "waybar", "rofi theme", "animation", "blur", "game mode", "refresh bar")):
        return "Theme"
    if "keyboard" in d:
        return "Hardware"
    if "float" in d:
        return "Window"
    if any(k in d for k in ("workspace", "special workspace")):
        return "Workspace"
    if any(k in d for k in (
        "app launcher", "terminal", "browser", "file manager", "code editor",
        "web search", "emoji", "clipboard", "calculator", "online music", "project switcher"
    )):
        return "Apps"
    if any(k in d for k in (
        "window", "focus ", "resize", "maximize", "fullscreen",
        "master", "split", "pseudo", "group", "pin or unpin", "opacity",
        "terminate active", "close active"
    )):
        return "Window"
    if any(k in d for k in (
        "volume", "mute", "play/pause", "track", "stop", "brightness",
        "touchpad", "touchscreen", "cpu turbo", "asus", "rgb",
        "fan profile", "airplane", "zoom in", "zoom out", "reset zoom"
    )) or c.startswith("xf86"):
        if "power" in d or "sleep" in d or "display mode" in d:
            return "System"
        return "Hardware"
    return "System"

def clean_desc(desc: str) -> str:
    desc = desc.strip()
    if not desc:
        return ""
    return desc[0].upper() + desc[1:]

entries = []
seen_keys = set()
ws_flags = {"switch": False, "move": False, "silent": False}
ov_zoom = {"in": False, "out": False}

for b in raw_binds:
    disp = (b.get("dispatcher") or "").strip()
    if "no_op" in disp:
        continue

    mask = b.get("modmask", 0)
    mods = [name for bit, name in MODS if mask & bit]
    kc = b.get("keycode")
    raw_key = b.get("key") or (f"code:{kc}" if kc else "")
    if not raw_key:
        continue

    desc = (b.get("description") or "").strip()

    # Collapse workspace 1..10 (code:10 .. code:19)
    if kc and 10 <= kc <= 19 and "SUPER" in mods:
        if "SHIFT" in mods:
            if not ws_flags["move"]:
                ws_flags["move"] = True
                entries.append(("Workspace", "SUPER + SHIFT + 1..0", "Move window to workspace 1–10"))
            continue
        elif "CTRL" in mods:
            if not ws_flags["silent"]:
                ws_flags["silent"] = True
                entries.append(("Workspace", "SUPER + CTRL + 1..0", "Move silently to workspace 1–10"))
            continue
        else:
            if not ws_flags["switch"]:
                ws_flags["switch"] = True
                entries.append(("Workspace", "SUPER + 1..0", "Switch to workspace 1–10"))
            continue

    # Collapse Overview zoom duplicates
    if "zoom in overview" in desc.lower():
        if not ov_zoom["in"]:
            ov_zoom["in"] = True
            entries.append(("Overview", "SUPER + = / +", "Zoom in overview (hold)"))
        continue
    if "zoom out overview" in desc.lower():
        if not ov_zoom["out"]:
            ov_zoom["out"] = True
            entries.append(("Overview", "SUPER + -", "Zoom out overview (hold)"))
        continue

    # Collapse duplicate AudioPlay / AudioPause (keep MediaPlayPause)
    if raw_key in ("XF86AudioPlay", "XF86AudioPause"):
        continue

    # Clean ALT+SHIFT+SHIFT_L / ALT+SHIFT+ALT_L
    if raw_key == "SHIFT_L" and "ALT" in mods:
        combo = "ALT + SHIFT (L)"
    elif raw_key == "ALT_L" and "SHIFT" in mods:
        combo = "SHIFT + ALT (L)"
    else:
        pretty_key = KEY_ALIASES.get(raw_key, raw_key.upper() if len(raw_key) == 1 else raw_key)
        combo = " + ".join(mods + [pretty_key])

    label = clean_desc(desc) if desc else disp
    if not label:
        continue

    dedup_key = (combo.lower(), label.lower())
    if dedup_key in seen_keys:
        continue
    seen_keys.add(dedup_key)

    cat = categorize(combo, label)
    entries.append((cat, combo, label))

entries.sort(key=lambda item: (CAT_ORDER.get(item[0], 99), item[1].lower()))

for cat, combo, label in entries:
    icon = CAT_ICON.get(cat, "•")
    cat_col = f"{icon} {cat:<9}"
    combo_col = f"{combo:<24}"
    row = (
        f"<span foreground='{accent_color}'>{html.escape(cat_col)}</span>"
        f"  <span weight='bold' foreground='{fg_color}'>{html.escape(combo_col)}</span>"
        f"  {html.escape(label)}"
    )
    print(row)
PYEOF
)

if (( ${#output[@]} == 0 )); then
  notify-send -u low "Keybinds" "No keybinds found."
  exit 1
fi

rows=$(printf '%s\n' "${output[@]}")

chosen=$(printf '%s\n' "$rows" | rofi -dmenu -i -markup-rows -no-custom -config "$rofi_theme")

if [[ -n "$chosen" ]]; then
  # Strip Pango markup and extract the keybind combo (2nd column)
  plain=$(printf '%s' "$chosen" | sed -E 's/<[^>]+>//g')
  combo=$(printf '%s' "$plain" | awk -F'  +' '{ gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2 }')
  if [[ -n "$combo" ]] && command -v wl-copy >/dev/null 2>&1; then
    printf '%s' "$combo" | wl-copy
    notify-send -u low "Keybind Copied" "$combo"
  fi
fi
