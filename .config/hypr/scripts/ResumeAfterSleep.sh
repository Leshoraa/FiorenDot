#!/usr/bin/env bash
# Author: Fioren (@Leshoraa)
# Cleanly restore display DPMS, wake idle/VFR frame state, and defer audio stack recovery after suspend.

set -u

ensure_dpms_on() {
    # Only dispatch dpms("on") if an active monitor reports dpmsStatus=false,
    # avoiding redundant DRM modesets that cancel active page-flips on amdgpu.
    if hyprctl monitors -j 2>/dev/null | grep -q '"dpmsStatus":[[:space:]]*false'; then
        hyprctl eval 'hl.dispatch(hl.dsp.dpms("on"))' >/dev/null 2>&1 || true
    fi
}

# 1. Immediate DPMS check on wake
ensure_dpms_on
pidof hyprlock >/dev/null 2>&1 && "$HOME/.local/bin/hyprlock-fprint" --ctl resume >/dev/null 2>&1 || true

# 2. Gentle input/VFR wake + delayed DPMS guard in background so hypridle never blocks
(
    sleep 0.25
    ensure_dpms_on

    # Nudge pointer by 1px and back to reset ext_idle_notifier (prevents 30s lock DPMS-off
    # firing right after wake) and trigger a fresh compositor frame for VFR/PSR.
    export YDOTOOL_SOCKET="${YDOTOOL_SOCKET:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/.ydotool_socket}"
    if command -v ydotool >/dev/null 2>&1 && [[ -S "$YDOTOOL_SOCKET" ]]; then
        ydotool mousemove -x 1 -y 0 >/dev/null 2>&1 || true
        ydotool mousemove -x -1 -y 0 >/dev/null 2>&1 || true
    fi

    sleep 0.5
    ensure_dpms_on

    # Re-apply touchscreen enabled state if it was active before suspend
    TS_STATUS="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/touchscreen.status"
    if [[ -f "$TS_STATUS" ]] && [[ "$(cat "$TS_STATUS" 2>/dev/null)" == "enabled" ]]; then
        sleep 0.4
        if [[ ! -e "/sys/bus/i2c/drivers/i2c_hid_acpi/i2c-WDHT1F01:00" ]] && [[ -e "/sys/bus/i2c/devices/i2c-WDHT1F01:00" ]]; then
            printf '%s\n' 'i2c-WDHT1F01:00' | sudo -n /usr/bin/tee /sys/bus/i2c/drivers/i2c_hid_acpi/bind >/dev/null 2>&1 || true
            sleep 0.5
        fi
        hyprctl eval "hl.device({ name = 'wdht1f01:00-2575:0911', enabled = true }); hl.device({ name = 'wdht1f01:00-2575:0911-stylus', enabled = true }); hl.config({ input = { touchdevice = { enabled = true } } })" >/dev/null 2>&1 || true
        systemctl --user restart touchscreen-gestures.service >/dev/null 2>&1 || true
    fi
) >/dev/null 2>&1 &

# 3. Recover WirePlumber asynchronously without stalling wake/UI
(
    sleep 1.2
    systemctl --user restart wireplumber >/dev/null 2>&1 || true
) >/dev/null 2>&1 &
