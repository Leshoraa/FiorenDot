#!/usr/bin/env bash
# ==============================================================================
# BatteryLimitToggle.sh
# Smart Battery Health Management & Notification Daemon
# ==============================================================================

# Locate power supply interfaces dynamically
BAT_DIR="/sys/class/power_supply/BATT"
[ ! -d "$BAT_DIR" ] && BAT_DIR=$(find /sys/class/power_supply -maxdepth 1 -name "BAT*" 2>/dev/null | head -n 1)

AC_DIR="/sys/class/power_supply/ACAD"
[ ! -d "$AC_DIR" ] && AC_DIR=$(find /sys/class/power_supply -maxdepth 1 -name "AC*" 2>/dev/null | head -n 1)

THRESHOLD_FILE="$BAT_DIR/charge_control_end_threshold"
BAT_STATUS_FILE="$BAT_DIR/status"
BAT_CAPACITY_FILE="$BAT_DIR/capacity"
AC_ONLINE_FILE="$AC_DIR/online"

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}"
TIMER_FILE="$CACHE_DIR/battery_limit_100_start"
OVERRIDE_FILE="$CACHE_DIR/battery_override_start"
PERSISTENT_FILE="$STATE_DIR/battery_charge_limit"
SYS_STATE_FILE="/etc/asus-battery-charge-threshold"
SOAK_SECONDS=7200         # 2 hours at >=99%/Full on AC before auto-reverting 100% -> 80%

NOTIFY_ID_FILE="${XDG_RUNTIME_DIR:-/tmp}/battery_limit_notify_id"

# Send desktop notifications without icons (updates in-place)
send_notify() {
    local title="$1"
    local msg="$2"
    local urgency="${3:-normal}"

    local replace_arg=()
    if [ -f "$NOTIFY_ID_FILE" ]; then
        local old_id
        old_id=$(cat "$NOTIFY_ID_FILE" 2>/dev/null || echo "")
        if [ -n "$old_id" ]; then
            replace_arg=("-r" "$old_id")
        fi
    fi

    local new_id
    new_id=$(notify-send "${replace_arg[@]}" -p -u "$urgency" \
        -h string:x-canonical-private-synchronous:battery_status \
        -i "" -a "Battery" "$title" "$msg" 2>/dev/null || true)

    if [ -n "$new_id" ]; then
        echo "$new_id" > "$NOTIFY_ID_FILE" 2>/dev/null || true
    fi
}

get_threshold() {
    local val=""
    if [ -r "$THRESHOLD_FILE" ] && read -r val < "$THRESHOLD_FILE" 2>/dev/null; then
        printf '%s\n' "${val:-100}"
    else
        echo "100"
    fi
}

get_capacity() {
    local val=""
    if [ -r "$BAT_CAPACITY_FILE" ] && read -r val < "$BAT_CAPACITY_FILE" 2>/dev/null; then
        printf '%s\n' "${val:-0}"
    else
        echo "0"
    fi
}

get_battery_status() {
    local val=""
    if [ -r "$BAT_STATUS_FILE" ] && read -r val < "$BAT_STATUS_FILE" 2>/dev/null; then
        printf '%s\n' "$val"
    else
        echo ""
    fi
}

is_charger_plugged() {
    local ac=0
    local st=""
    if [ -r "$AC_ONLINE_FILE" ]; then
        read -r ac < "$AC_ONLINE_FILE" 2>/dev/null || ac=0
    fi
    if [ -r "$BAT_STATUS_FILE" ]; then
        read -r st < "$BAT_STATUS_FILE" 2>/dev/null || st=""
    fi
    if [ "${ac:-0}" -eq 1 ] || [ "$st" = "Charging" ] || [ "$st" = "Full" ]; then
        return 0
    fi
    return 1
}

get_saved_limit() {
    local target=""
    if [ -r "$SYS_STATE_FILE" ] && [ -s "$SYS_STATE_FILE" ]; then
        read -r target < "$SYS_STATE_FILE" 2>/dev/null || target=""
    fi
    if [ -z "$target" ] && [ -r "$PERSISTENT_FILE" ] && [ -s "$PERSISTENT_FILE" ]; then
        read -r target < "$PERSISTENT_FILE" 2>/dev/null || target=""
    fi
    if [ "$target" != "80" ] && [ "$target" != "100" ]; then
        target="80"
    fi
    echo "$target"
}

save_limit_state() {
    local val="$1"
    local saved="80"
    if [ "$val" -ge 100 ]; then
        saved="100"
    fi

    mkdir -p "$STATE_DIR" 2>/dev/null || true
    echo "$saved" > "$PERSISTENT_FILE" 2>/dev/null || true
    if [ -w "$SYS_STATE_FILE" ]; then
        echo "$saved" > "$SYS_STATE_FILE" 2>/dev/null || true
    fi
    rm -f "$TIMER_FILE" "$OVERRIDE_FILE" 2>/dev/null || true
}

set_threshold() {
    local val="$1"
    if [ ! -f "$THRESHOLD_FILE" ]; then
        send_notify "Battery Error" "Hardware does not support charge threshold." "critical"
        return 1
    fi

    # 1. Direct write (if permissions are 0666)
    if echo "$val" > "$THRESHOLD_FILE" 2>/dev/null; then
        save_limit_state "$val"
        return 0
    fi

    # 2. Sudo without password
    if sudo -n tee "$THRESHOLD_FILE" <<< "$val" >/dev/null 2>&1; then
        save_limit_state "$val"
        return 0
    fi

    # 3. Fallback to pkexec
    if pkexec sh -c "echo $val > '$THRESHOLD_FILE' && chmod 0666 '$THRESHOLD_FILE' && echo $val > '$SYS_STATE_FILE' && chmod 0666 '$SYS_STATE_FILE'" 2>/dev/null; then
        save_limit_state "$val"
        return 0
    fi

    send_notify "Battery Error" "Root permission required." "critical"
    return 1
}

toggle() {
    local target
    if [ -n "${SWAYNC_TOGGLE_STATE:-}" ]; then
        if [ "$SWAYNC_TOGGLE_STATE" = "true" ]; then
            target=100
        else
            target=80
        fi
    else
        local current
        current=$(get_threshold)
        if [ "$current" -eq 80 ]; then
            target=100
        else
            target=80
        fi
    fi

    if set_threshold "$target"; then
        if [ "$target" -eq 100 ]; then
            send_notify "Battery Limit" "100%"
        else
            send_notify "Battery Limit" "80%"
        fi
    fi
}

status() {
    local current
    current=$(get_threshold)

    # 100%: active (true), 80%: inactive (false)
    if [ "$current" -ge 100 ]; then
        echo "true"
    else
        echo "false"
    fi
}

restore() {
    rm -f "$OVERRIDE_FILE" "$TIMER_FILE" 2>/dev/null || true

    local target
    target=$(get_saved_limit)

    local current
    current=$(get_threshold)
    if [ "$current" -ne "$target" ]; then
        set_threshold "$target"
    fi
}

# Daemon loop: Monitors battery status, handles plug/unplug, low battery, and enforces manual limit
daemon_loop() {
    restore

    local prev_ac=""
    local notified_low=false
    local notified_crit=false
    local notified_limit=false

    # Initial AC status reading
    if is_charger_plugged; then
        prev_ac=1
        local cap
        cap=$(get_capacity)
        local thresh
        thresh=$(get_threshold)
        if [ "$cap" -ge "$thresh" ]; then
            notified_limit=true
        fi
    else
        prev_ac=0
    fi

    local udev_fd=""
    if command -v udevadm >/dev/null 2>&1; then
        exec {udev_fd}< <(exec udevadm monitor --udev --subsystem-match=power_supply 2>/dev/null) || udev_fd=""
    fi

    while true; do
        local current_ac=0
        if is_charger_plugged; then
            current_ac=1
        fi

        local cap
        cap=$(get_capacity)
        local thresh
        thresh=$(get_threshold)

        # 1. AC Plug / Unplug Transition Detection
        if [ -n "$prev_ac" ] && [ "$current_ac" -ne "$prev_ac" ]; then
            if [ "$current_ac" -eq 1 ]; then
                # Charger connected
                if [ "$cap" -ge "$thresh" ]; then
                    send_notify "Battery" "Plugged in (${cap}%)"
                    notified_limit=true
                else
                    send_notify "Battery" "Charging (${cap}%)"
                    notified_limit=false
                fi
                notified_low=false
                notified_crit=false
            else
                # Charger disconnected (keep manual limit intact)
                send_notify "Battery" "Discharging (${cap}%)"
                notified_limit=false
            fi
            prev_ac="$current_ac"
        fi

        # 2. Low Battery Warning while discharging
        if [ "$current_ac" -eq 0 ]; then
            if [ "$cap" -le 5 ] && [ "$notified_crit" = false ]; then
                send_notify "Battery" "Critical (${cap}%)" "critical"
                notified_crit=true
                notified_low=true
            elif [ "$cap" -lt 15 ] && [ "$notified_low" = false ]; then
                send_notify "Battery" "Low (${cap}%)" "critical"
                notified_low=true
            elif [ "$cap" -ge 20 ]; then
                notified_low=false
                notified_crit=false
            fi
        else
            # Reset low battery state when battery level recovers
            if [ "$cap" -ge 20 ]; then
                notified_low=false
                notified_crit=false
            fi
        fi

        # 3. Charging Limit Reached Notification
        if [ "$current_ac" -eq 1 ]; then
            if [ "$cap" -ge "$thresh" ] && [ "$notified_limit" = false ]; then
                send_notify "Battery Limit" "Reached ${thresh}%"
                notified_limit=true
            elif [ "$cap" -lt "$((thresh - 4))" ]; then
                notified_limit=false
            fi
        fi

        # 4. Enforce Saved Manual Hardware Threshold (countering ASUS EC resets after sleep/resume)
        local saved_limit
        saved_limit=$(get_saved_limit)
        if [ "$thresh" -ne "$saved_limit" ]; then
            set_threshold "$saved_limit"
            thresh="$saved_limit"
        fi

        # 5. Safe Smart Soak: revert 100% -> 80% only after staying full (>=99%/Full) on AC for SOAK_SECONDS
        local st
        st=$(get_battery_status)
        if [ "$thresh" -ge 100 ] && [ "$current_ac" -eq 1 ] && { [ "$cap" -ge 99 ] || [ "$st" = "Full" ]; }; then
            local now
            printf -v now '%(%s)T' -1
            if [ ! -f "$TIMER_FILE" ]; then
                printf '%s\n' "$now" > "$TIMER_FILE" 2>/dev/null || true
            else
                local start_time="" elapsed
                [ -r "$TIMER_FILE" ] && read -r start_time < "$TIMER_FILE" 2>/dev/null || start_time=""
                if [ -n "$start_time" ]; then
                    elapsed=$((now - start_time))
                    if [ "$elapsed" -ge "$SOAK_SECONDS" ]; then
                        if set_threshold 80; then
                            send_notify "Battery Limit" "80% (Auto after 2h at 100%)"
                            thresh=80
                        fi
                    fi
                else
                    printf '%s\n' "$now" > "$TIMER_FILE" 2>/dev/null || true
                fi
            fi
        elif [ -f "$TIMER_FILE" ]; then
            rm -f "$TIMER_FILE" 2>/dev/null || true
        fi

        if [ -n "${udev_fd:-}" ]; then
            local rc=0
            read -r -t 20 -u "$udev_fd" _ || rc=$?
            if [ "$rc" -eq 0 ]; then
                while read -r -t 0.1 -u "$udev_fd" _; do :; done
            elif [ "$rc" -le 128 ]; then
                exec {udev_fd}<&- 2>/dev/null || true
                udev_fd=""
                sleep 20
            fi
        else
            sleep 20
        fi
    done
}

case "$1" in
    toggle)
        toggle
        ;;
    status)
        status
        ;;
    restore)
        restore
        ;;
    daemon)
        daemon_loop
        ;;
    80)
        set_threshold 80
        send_notify "Battery Limit" "80%"
        ;;
    100)
        set_threshold 100
        send_notify "Battery Limit" "100%"
        ;;
    *)
        echo "Usage: $0 {toggle|status|restore|daemon|80|100}"
        exit 1
        ;;
esac
