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
restore_blur() {
    if [ "$BLUR_WAS" = "false" ]; then
        hyprctl eval 'hl.config({ decoration = { blur = { enabled = false } } })' >/dev/null 2>&1 || true
        BLUR_WAS="restored"
    fi
}
trap restore_blur EXIT INT TERM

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

# Restore global blur immediately before executing lock/suspend/power actions
restore_blur

# Execute action
case "$selected_option" in
    "$lock")
        hyprlock
        ;;
    "$logout")
        hyprctl eval 'hl.dispatch(hl.dsp.exit())'
        ;;
    "$sleep")
        systemctl suspend
        ;;
    "$reboot")
        systemctl reboot
        ;;
    "$shutdown")
        systemctl poweroff
        ;;
esac
