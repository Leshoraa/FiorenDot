#!/usr/bin/env bash
# /* ---- 💫 https://github.com/JaKooLit 💫 ---- */  ##
# Modified by: Fioren (@Leshoraa)
# Toggle window transparency and blur globally (Super + Alt + O)

notif="$HOME/.config/swaync/images"
STATE=$(hyprctl -j getoption decoration:blur:enabled | jq -r '.bool')

if [ "$STATE" = "true" ]; then
    hyprctl eval 'hl.config({ decoration = { active_opacity = 1.0, inactive_opacity = 1.0, blur = { enabled = false } } }); hl.window_rule({ name = "solid-opaque", match = { class = ".*" }, opacity = "1.0 1.0", no_blur = true })' >/dev/null
    notify-send -e -u low -h string:x-canonical-private-synchronous:blur_toggle -i "$notif/ja.png" "Display" "Solid Mode: Transparansi & Blur Mati"
else
    hyprctl reload config-only >/dev/null
    notify-send -e -u low -h string:x-canonical-private-synchronous:blur_toggle -i "$notif/note.png" "Display" "Glass Mode: Transparansi & Blur Aktif"
fi
