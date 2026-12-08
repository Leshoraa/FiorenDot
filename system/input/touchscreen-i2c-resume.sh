#!/usr/bin/env bash
# ==============================================================================
# /usr/lib/systemd/system-sleep/touchscreen-i2c-resume.sh
# Prevent i2c_hid_acpi i2c-WDHT1F01:00 resume error -121 during s2idle
# by unbinding before eDP power-down and rebinding after amdgpu wakes eDP.
# Leaves touchpad (i2c-ASUE140D:00) completely untouched.
# ==============================================================================

DEV="i2c-WDHT1F01:00"
DRV_DIR="/sys/bus/i2c/drivers/i2c_hid_acpi"
DEV_DIR="/sys/bus/i2c/devices/$DEV"
STATE_FILE="/run/wdht1f01_was_bound"

case "$1" in
    pre)
        rm -f "$STATE_FILE" 2>/dev/null || true
        if [ -e "$DRV_DIR/$DEV" ]; then
            touch "$STATE_FILE" 2>/dev/null || true
            echo "$DEV" > "$DRV_DIR/unbind" 2>/dev/null || true
        fi
        ;;
    post)
        if [ -f "$STATE_FILE" ] || { [ -e "$DEV_DIR" ] && [ ! -e "$DRV_DIR/$DEV" ]; }; then
            rm -f "$STATE_FILE" 2>/dev/null || true
            # Run in a detached transient unit so systemd-suspend.service cgroup cleanup
            # does not kill the delayed rebind when this sleep hook exits.
            if command -v systemd-run >/dev/null 2>&1; then
                systemd-run --no-block --collect --unit=touchscreen-i2c-rebind \
                    /usr/bin/bash -c "sleep 0.5; [ -e '$DEV_DIR' ] && [ ! -e '$DRV_DIR/$DEV' ] && printf '%s\n' '$DEV' > '$DRV_DIR/bind'" \
                    >/dev/null 2>&1 || {
                        sleep 0.5
                        if [ -e "$DEV_DIR" ] && [ ! -e "$DRV_DIR/$DEV" ]; then
                            printf '%s\n' "$DEV" > "$DRV_DIR/bind" 2>/dev/null || true
                        fi
                    }
            else
                sleep 0.5
                if [ -e "$DEV_DIR" ] && [ ! -e "$DRV_DIR/$DEV" ]; then
                    printf '%s\n' "$DEV" > "$DRV_DIR/bind" 2>/dev/null || true
                fi
            fi
        fi
        ;;
esac

exit 0
