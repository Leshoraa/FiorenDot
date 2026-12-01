#!/usr/bin/env bash

# Toggle off if a Rofi instance is already open
if pgrep -x rofi >/dev/null; then
    pkill -x rofi
    exit 0
fi

# Rofi power menu theme
THEME="$HOME/.config/rofi/powermenu.rasi"

# Keep power menu blurred even when Solid Mode (ChangeBlur.sh) disabled global blur
BLUR_WAS=$(hyprctl -j getoption decoration:blur:enabled | jq -r '.bool')
restore_blur_now() {
    if [ "$BLUR_WAS" = "false" ]; then
        hyprctl eval 'hl.config({ decoration = { blur = { enabled = false } } })' >/dev/null 2>&1 || true
        BLUR_WAS="restored"
    fi
}
restore_blur_after_fade() {
    if [ "$BLUR_WAS" = "false" ]; then
        BLUR_WAS="restoring"
        (
            sleep 0.75
            pgrep -x rofi >/dev/null || hyprctl eval 'hl.config({ decoration = { blur = { enabled = false } } })' >/dev/null 2>&1 || true
        ) >/dev/null 2>&1 &
    fi
}
trap restore_blur_now INT TERM

if [ "$BLUR_WAS" = "false" ]; then
    hyprctl eval 'hl.config({ decoration = { blur = { enabled = true } } })' >/dev/null 2>&1 || true
fi

# Option Icons (Nerd Font)
lock="󰌾"
logout="󰍃"
sleep="󰤄"
reboot="󰑓"
shutdown="󰐥"

# Menu entries
options="$shutdown\n$reboot\n$sleep\n$logout\n$lock"

# Prompt via Rofi
selected_option=$(echo -e "$options" | rofi -dmenu \
                  -i \
                  -selected-row 2 \
                  -p "See you later, $(whoami)!" \
                  -theme "$THEME")

# Execute action (delay blur restore on dismiss so fadeLayersOut finishes smoothly)
case "$selected_option" in
    "$lock")
        restore_blur_now
        "$HOME/.local/bin/hyprlock-fprint"
        ;;
    "$logout")
        restore_blur_after_fade
        hyprctl eval 'hl.dispatch(hl.dsp.exit())'
        ;;
    "$sleep")
        restore_blur_now
        systemctl suspend
        ;;
    "$reboot")
        restore_blur_now
        systemctl reboot
        ;;
    "$shutdown")
        restore_blur_now
        systemctl poweroff
        ;;
    *)
        restore_blur_after_fade
        ;;
esac
