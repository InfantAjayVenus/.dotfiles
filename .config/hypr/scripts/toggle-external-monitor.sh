#!/usr/bin/env bash
set -euo pipefail

INTERNAL_MON="eDP-1"

connected_count=0
external_mons=""

for status_file in /sys/class/drm/card*-*/status; do
    [ -r "$status_file" ] || continue
    if [ "$(cat "$status_file")" = "connected" ]; then
        connected_count=$((connected_count + 1))
        connector="$(basename "$(dirname "$status_file")")"
        connector="${connector#card*-}"
        case "$connector" in
            "$INTERNAL_MON"|eDP-*)
                ;;
            *)
                external_mons="$external_mons $connector"
                ;;
        esac
    fi
done

external_mons="${external_mons# }"

# Only act when more than one monitor is connected and at least one external monitor is present
if [ "$connected_count" -le 1 ] || [ -z "$external_mons" ]; then
    echo "Skipping: connected_count=$connected_count external_mons='$external_mons'" >&2
    exit 0
fi

active_monitors_json="$(hyprctl monitors -j)"
enabled_externals=""

for ext_mon in $external_mons; do
    if printf '%s\n' "$active_monitors_json" | jq -e --arg mon "$ext_mon" 'any(.[]; .name == $mon and (.disabled // false | not))' >/dev/null; then
        enabled_externals="$enabled_externals $ext_mon"
    fi
done

enabled_externals="${enabled_externals# }"

if [ -n "$enabled_externals" ]; then
    workspaces_json="$(hyprctl workspaces -j)"
    for ext_mon in $enabled_externals; do
        echo "Disabling $ext_mon..."
        for ws_id in $(printf '%s\n' "$workspaces_json" | jq -r --arg mon "$ext_mon" '.[] | select(.monitor == $mon and .id > 0) | .id'); do
            echo "Moving workspace $ws_id to $INTERNAL_MON"
            hyprctl eval "hl.dispatch(hl.dsp.workspace.move({ workspace = $ws_id, monitor = \"$INTERNAL_MON\" }))"
        done

        hyprctl eval "hl.monitor({ output = \"$ext_mon\", disabled = true })"
    done
else
    for ext_mon in $external_mons; do
        echo "Enabling $ext_mon..."
        hyprctl eval "hl.monitor({ output = \"$ext_mon\", mode = \"preferred\", position = \"auto\", scale = \"auto\", disabled = false })"
    done
fi
