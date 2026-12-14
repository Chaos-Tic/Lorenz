#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
command -v hyprctl >/dev/null || { echo 'Hyprland is required.' >&2; exit 1; }
command -v pkg-config >/dev/null && pkg-config --exists 'hyprland >= 0.57' || {
    echo 'Install Hyprland 0.57+ development headers first.' >&2; exit 1;
}
command -v lorenz-desktop >/dev/null || [[ -x "$HOME/.local/bin/lorenz-desktop" ]] || {
    echo 'Install Lorenz desktop first.' >&2; exit 1;
}
build_dir=${LORENZ_HYPRLAND_BUILD_DIR:-$root/build/hyprland}
cmake -S "$root/integrations/hyprland" -B "$build_dir" -DCMAKE_BUILD_TYPE=Release
cmake --build "$build_dir" --parallel 2
dest="$HOME/.local/lib/lorenz/lorenz-hyprland.so"
mkdir -p "$(dirname "$dest")"
if [[ -f $dest && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
    hyprctl plugin unload "$dest" >/dev/null 2>&1 || true
fi
install -m755 "$build_dir/lorenz-hyprland.so" "$dest"
if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
    hyprctl plugin load "$dest"
fi
printf 'Installed: %s\n' "$dest"
cat <<'EOF'
For future sessions, add these lines to your Hyprland Lua config:
  hl.window_rule({
    match = { class = "^lorenz-desktop$", title = "^Lorenz wheel$" },
    decorate = false, border_size = 0, no_shadow = true, no_blur = true, no_anim = true,
    ["hyprbars:no_bar"] = true,
  })
  hl.plugin.load(os.getenv("HOME") .. "/.local/lib/lorenz/lorenz-hyprland.so")
EOF
printf 'Rebuild this plugin after every Hyprland update.\n'
