# Drag gesture for Hyprland

[Back to Lorenz](../../README.md)

**Experimental.** On Hyprland 0.57, drag local files from a Wayland application
and tap Shift, Ctrl or Alt to open the corresponding Lorenz wheel. The key must
be pressed after the drag starts. The original drag is cancelled once the wheel
has started, so file operations cannot accidentally move the source; then click
a sector. See [what was checked](#what-was-checked) before relying on it.

The plugin reads `text/uri-list` from the drag source and ignores remote URLs.
It runs the existing `lorenz-desktop` wheel; conversions run outside Hyprland.

- A selection of more than 128 local paths, or more than 256 KiB of URI data,
  opens no wheel: the drag stays an ordinary drag and drop. The plugin never
  acts on part of a selection.
- The wheel keys are read at each gesture from the file the settings dialog
  writes: `lorenz/lorenz.conf` below `$XDG_CONFIG_HOME`, or below `~/.config`
  when that variable is unset.
- `lorenz-desktop` is taken from `~/.local/bin` when it is there (where
  `./install.sh` puts it), otherwise from the `PATH` of the Hyprland session.
  If it cannot be started, the drag is left untouched.

Build and load against the Hyprland headers installed on your machine:

```sh
./scripts/install-hyprland.sh
```

This installs the module for the current user and loads it into the current
Hyprland session. To make the wheel a bare overlay and load it at login, add
these lines to your Hyprland Lua config:

```lua
hl.window_rule({
    match = { class = "^lorenz-desktop$", title = "^Lorenz wheel$" },
    decorate = false, border_size = 0, no_shadow = true, no_blur = true, no_anim = true,
    ["hyprbars:no_bar"] = true,
})
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/lorenz/lorenz-hyprland.so")
```

The rule removes Hyprland's frame and blur across the transparent window
rectangle, plus Omarchy's optional floating-window titlebar. It applies only
to the wheel. The tray companion and batch manager keep their
usual window decorations.

If your distribution includes `hyprpm`, the repository also has a
`hyprpm.toml` manifest. The plugin uses Hyprland's internal drag API, so rebuild
it after every Hyprland update. `scripts/build-hyprland.sh` (run by the
installer) refuses a Hyprland that lacks a function the plugin needs, and an
incompatible drag API causes loading to fail rather than silently intercepting
another function.

Remove it with `./scripts/uninstall-hyprland.sh`, then remove the Lua lines.

## What was checked

- By hand, in a nested Hyprland 0.57.2 session (2026-12-14): a real Wayland URI
  drag with a virtual pointer and a **Shift** key press. The source received a
  URI request and a cancellation, and the wheel opened at the pointer with the
  file argument inside the nested session.
- On every CI run: the plugin builds against the Hyprland packaged by Arch
  Linux (0.57.2 on 2026-12-14) and every compositor function it needs exists
  there. CI starts no compositor, so it does not exercise the gesture.
- On every CI run: `tests/hyprland_selection.cpp` covers the settings location,
  the lookup of `lorenz-desktop`, the 128-path limit and a URI list larger than
  the pipe capacity.

## Not checked yet

- The Ctrl and Alt wheels, and wheel keys changed in the settings, in a
  Hyprland session.
- An ordinary drag and drop with the plugin loaded, when no key is tapped or
  the wheel is dismissed.
- A complete gesture on a real Hyprland session, down to the converted file.
- Hyprland versions other than 0.57.2, XWayland drag sources and touch drags.
