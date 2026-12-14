#!/usr/bin/env bash
# Build the Hyprland plugin against the installed headers, then check that the
# installed compositor provides every symbol the plugin needs, including the
# drag function it hooks. Prints the path of the module on success.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
command -v pkg-config >/dev/null && pkg-config --exists 'hyprland >= 0.57' || {
    echo 'Install Hyprland 0.57+ development headers first.' >&2; exit 1;
}
compositor=$(command -v Hyprland || command -v hyprland) || { echo 'Hyprland is required.' >&2; exit 1; }
build_dir=${LORENZ_HYPRLAND_BUILD_DIR:-$root/build/hyprland}
cmake -S "$root/integrations/hyprland" -B "$build_dir" -DCMAKE_BUILD_TYPE=Release >&2
cmake --build "$build_dir" --parallel 2 >&2
module="$build_dir/lorenz-hyprland.so"

list=$(mktemp)
trap 'rm -f "$list"' EXIT
libraries() { ldd "$1" | awk '$3 ~ /^\// { print $3 }'; }
mapfile -t provided < <({ printf '%s\n' "$compositor"; libraries "$compositor"; libraries "$module"; } | sort -u)
nm -D --defined-only "${provided[@]}" 2>/dev/null | awk 'NF >= 3 { print $NF }' | sed 's/@.*//' | sort -u > "$list"
missing=$(nm -D --undefined-only "$module" | awk '$1 == "U" { print $2 }' | sed 's/@.*//' | sort -u | comm -23 - "$list")
hook=$(grep -o 'dlsym(RTLD_DEFAULT, "[^"]*")' "$root/integrations/hyprland/plugin.cpp" | cut -d'"' -f2)
grep -qxF "$hook" "$list" || missing+=$'\n'"$hook (drag hook)"
if [[ -n ${missing//[$'\n']/} ]]; then
    printf 'This Hyprland (%s) lacks symbols the plugin needs:\n%s\n' "$(pkg-config --modversion hyprland)" "$missing" >&2
    exit 1
fi
printf 'Built for Hyprland %s; all compositor symbols found.\n' "$(pkg-config --modversion hyprland)" >&2
printf '%s\n' "$module"
