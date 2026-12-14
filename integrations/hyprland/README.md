# Drag gesture for Hyprland

[Back to Lorenz](../../README.md)

On Hyprland 0.57+, drag local files from a Wayland application and tap Shift,
Ctrl or Alt to open the corresponding Lorenz wheel. The key must be pressed
after the drag starts. The original drag is cancelled before the wheel opens,
so file operations cannot accidentally move the source.

The plugin reads `text/uri-list` from the drag source, accepts at most 128 local
paths or 256 KiB of data, and ignores remote URLs. It runs the existing
`lorenz-desktop` wheel; conversions run outside Hyprland. The configured wheel
keys in Lorenz's settings are read on each gesture.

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
it after every Hyprland update. An incompatible drag API causes loading to
fail rather than silently intercepting another function.

Remove it with `./scripts/uninstall-hyprland.sh`, then remove the Lua lines.

The implementation was verified in a nested Hyprland 0.57.2 session with a
real Wayland URI drag, a virtual pointer and a Shift key press. The source
received a URI request and cancellation, and the wheel opened with the file
argument inside the nested session. Other Hyprland versions, XWayland drag
sources and touch drags still need validation.
