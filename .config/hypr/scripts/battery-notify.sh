#!/usr/bin/env bash
set -euo pipefail

# Ensure only one instance runs per user session
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/battery-notify.lock"
LOG_FILE="${XDG_RUNTIME_DIR:-/tmp}/battery-notify.log"
exec 9>"$LOCK_FILE"
flock -n 9 || exit 0

# Auto-detect battery device
BAT_DIR="${BAT_DIR:-}"
if [ -z "$BAT_DIR" ]; then
    for dir in /sys/class/power_supply/BAT*; do
        if [ -r "$dir/capacity" ] && [ -r "$dir/status" ]; then
            BAT_DIR="$dir"
            break
        fi
    done
fi

if [ -z "$BAT_DIR" ] || [ ! -r "$BAT_DIR/capacity" ] || [ ! -r "$BAT_DIR/status" ]; then
    echo "No readable battery found in /sys/class/power_supply/" >&2
    exit 1
fi

POLL_INTERVAL="${POLL_INTERVAL:-30}"

notified_80=false
notified_90=false
last_discharge_step=100
initialized=false

notify_battery() {
    local urgency="$1"
    local icon="$2"
    local summary="$3"
    local body="$4"
    printf '%s [%s] %s: %s\n' "$(date '+%F %T')" "$urgency" "$summary" "$body" >> "$LOG_FILE" 2>/dev/null || true
    notify-send \
        -a "Battery" \
        -u "$urgency" \
        -i "$icon" \
        -h "string:x-dunst-stack-tag:battery" \
        "$summary" \
        "$body" || true
}

while true; do
    read -r status < "$BAT_DIR/status" || { sleep "$POLL_INTERVAL"; continue; }
    read -r capacity < "$BAT_DIR/capacity" || { sleep "$POLL_INTERVAL"; continue; }

    if [[ ! "$capacity" =~ ^[0-9]+$ ]]; then
        sleep "$POLL_INTERVAL"
        continue
    fi

    if [ "$initialized" = false ]; then
        if [ "$status" = "Charging" ] || [ "$status" = "Full" ] || [ "$status" = "Not charging" ]; then
            [ "$capacity" -ge 80 ] && notified_80=true
            [ "$capacity" -ge 90 ] && notified_90=true
        elif [ "$status" = "Discharging" ]; then
            for t in 20 15 10 5; do
                if [ "$capacity" -le "$t" ]; then
                    last_discharge_step="$t"
                fi
            done
        fi
        initialized=true
        printf '%s [init] Started watching %s (%s %s%%)\n' "$(date '+%F %T')" "$BAT_DIR" "$status" "$capacity" >> "$LOG_FILE" 2>/dev/null || true
        sleep "$POLL_INTERVAL"
        continue
    fi

    if [ "$status" = "Charging" ]; then
        last_discharge_step=100
        if [ "$capacity" -lt 80 ]; then
            notified_80=false
            notified_90=false
        elif [ "$capacity" -lt 90 ]; then
            notified_90=false
        fi

        if [ "$capacity" -ge 90 ] && [ "$notified_90" = false ]; then
            notify_battery "normal" "battery-full-charged" "Battery at ${capacity}%" "Consider unplugging to preserve battery health."
            notified_90=true
            notified_80=true
        elif [ "$capacity" -ge 80 ] && [ "$notified_80" = false ]; then
            notify_battery "normal" "battery-good-charging" "Battery at ${capacity}%" "Charging — next alert at 90%."
            notified_80=true
        fi
    elif [ "$status" = "Discharging" ]; then
        notified_80=false
        notified_90=false

        for t in 5 10 15 20; do
            if [ "$capacity" -le "$t" ] && [ "$t" -lt "$last_discharge_step" ]; then
                if [ "$t" -le 10 ]; then
                    notify_battery "critical" "battery-caution" "Battery Low: ${capacity}%" "Battery dropped to ${t}% threshold. Plug in your charger."
                else
                    notify_battery "normal" "battery-low" "Battery at ${capacity}%" "Battery dropped to ${t}%."
                fi
                last_discharge_step="$t"
                break
            fi
        done
    elif [ "$status" = "Full" ] || [ "$status" = "Not charging" ]; then
        last_discharge_step=100
    fi

    sleep "$POLL_INTERVAL"
done
