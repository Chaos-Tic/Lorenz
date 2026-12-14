#!/usr/bin/env bash
set -euo pipefail
plugin="$HOME/.local/lib/lorenz/lorenz-hyprland.so"
if [[ -f $plugin ]]; then
    if command -v hyprctl >/dev/null && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
        hyprctl plugin unload "$plugin" >/dev/null 2>&1 || true
    fi
    rm -- "$plugin"
fi
printf 'Hyprland plugin removed. Remove its window rule and hl.plugin.load line from your config if present.\n'
