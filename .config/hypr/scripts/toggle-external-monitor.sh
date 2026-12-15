#!/usr/bin/env bash
set -euo pipefail

INTERNAL_MON="eDP-1"
EXTERNAL_MON="HDMI-A-1"

# Never touch the internal monitor
if [ "$EXTERNAL_MON" = "$INTERNAL_MON" ]; then
    exit 1
fi

connected_count=0
external_connected=false

for status_file in /sys/class/drm/card*-*/status; do
    [ -r "$status_file" ] || continue
    if [ "$(cat "$status_file")" = "connected" ]; then
        connected_count=$((connected_count + 1))
        connector="$(basename "$(dirname "$status_file")")"
        connector="${connector#card*-}"
        if [ "$connector" = "$EXTERNAL_MON" ]; then
            external_connected=true
        fi
    fi
done

# Only act when more than one monitor is connected and the target external monitor is connected
if [ "$connected_count" -le 1 ] || [ "$external_connected" != true ]; then
    echo "Skipping: connected_count=$connected_count external_connected=$external_connected (target=$EXTERNAL_MON)" >&2
    exit 0
fi

# Check if EXTERNAL_MON is currently enabled in Hyprland
if hyprctl monitors -j | jq -e --arg mon "$EXTERNAL_MON" 'any(.[]; .name == $mon and (.disabled // false | not))' >/dev/null; then
    echo "Disabling $EXTERNAL_MON..."
    for ws_id in $(hyprctl workspaces -j | jq -r --arg mon "$EXTERNAL_MON" '.[] | select(.monitor == $mon and .id > 0) | .id'); do
        echo "Moving workspace $ws_id to $INTERNAL_MON"
        hyprctl eval "hl.dispatch(hl.dsp.workspace.move({ workspace = $ws_id, monitor = \"$INTERNAL_MON\" }))"
    done

    hyprctl eval "hl.monitor({ output = \"$EXTERNAL_MON\", disabled = true })"
else
    echo "Enabling $EXTERNAL_MON..."
    hyprctl eval "hl.monitor({ output = \"$EXTERNAL_MON\", mode = \"preferred\", position = \"auto\", scale = \"auto\", disabled = false })"
fi
