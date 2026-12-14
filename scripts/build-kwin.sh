#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
# KWin's binary plugin ABI is version-specific. Build against the installed release.
header=/usr/include/kwin/config-kwin.h
[[ -f "$header" ]] || { echo 'Install the KWin development package first.' >&2; exit 1; }
version=$(sed -n 's/^#define KWIN_PLUGIN_VERSION_STRING "\([0-9.]*\)"/\1/p' "$header")
[[ "$version" == 6.* ]] || { echo "This integration requires KWin 6; found $version." >&2; exit 1; }
if [[ -n "${LORENZ_KWIN_BUILD_DIR:-}" ]]; then
    build_root="$LORENZ_KWIN_BUILD_DIR"
elif [[ -w "$root" ]]; then
    build_root="$root/build"
else
    build_root="${TMPDIR:-/tmp}/lorenz-kwin-${EUID:-0}"
fi
source_dir="$build_root/kwin-source-$version"
mkdir -p "$source_dir"
# Development packages do not all ship these private headers (Debian 13 lacks
# both). Missing ones come from the matching KWin release tag.
fetch() {
    local name=$1 series="${version%.*}.0"
    [[ -f "/usr/include/kwin/wayland/$name" || -s "$source_dir/$name" ]] && return 0
    curl --fail --silent --show-error --location \
      "https://invent.kde.org/plasma/kwin/-/raw/v$version/src/wayland/$name" \
      -o "$source_dir/$name" || \
    curl --fail --silent --show-error --location \
      "https://invent.kde.org/plasma/kwin/-/raw/v$series/src/wayland/$name" \
      -o "$source_dir/$name" || { rm -f "$source_dir/$name"; return 1; }
}
fetch abstract_data_source.h
# Only the releases whose data device header includes it have this one.
if grep -qs abstract_drop_handler.h /usr/include/kwin/wayland/datadevice.h; then fetch abstract_drop_handler.h; fi
# LORENZ_KWIN_EXTRA_INCLUDE adds a directory, for instance the distribution's
# own KWin sources when its package carries patches (used by the isolated test).
include="$source_dir${LORENZ_KWIN_EXTRA_INCLUDE:+;$LORENZ_KWIN_EXTRA_INCLUDE}"
cmake -S "$root/integrations/kwin" -B "$build_root/kwin" -DCMAKE_BUILD_TYPE=Release \
  -DKWIN_SOURCE_INCLUDE="$include" -DLORENZ_BUILD_ISOLATED_TEST_DRIVER=OFF
cmake --build "$build_root/kwin" --parallel 2
