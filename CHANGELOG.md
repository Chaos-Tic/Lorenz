# Changelog

## Unreleased

- Hyprland: an experimental plugin opens the wheels during a file drag on
  Hyprland 0.57 (Wayland). Tap Shift, Ctrl or Alt while dragging local files;
  the drag is cancelled and the wheel opens at the pointer. Build it against
  your Hyprland with `./scripts/install-hyprland.sh` (`./install.sh` offers it
  in a Hyprland session, off by default) and rebuild after each Hyprland
  update. Checked by hand in a nested Hyprland 0.57.2 session with the Shift
  wheel only; see `integrations/hyprland/README.md` for what is not checked
  yet.

## 1.2.5 — 2026-12-14

- Maintenance release: the libraries Lorenz is built with are updated
  (anyhow 1.0.105, clap 4.6.10, serde 1.0.230, serde_json 1.0.157, toml 1.2.3).
  Nothing changes in how Lorenz behaves.

## 1.2.4 — 2026-11-10

- Windows: the installer ships the Visual C++ runtime next to Lorenz, so it
  starts on a Windows that never had the runtime installed (it stopped there
  with a missing-library error). The release check refuses an installer that
  misses a runtime library.

## 1.2.3 — 2026-11-02

- The AppImage names its AppStream metadata `.appdata.xml`, so AppImageHub
  shows the summary and the description of Lorenz as well as its screenshots.

## 1.2.2 — 2026-11-02

- The AppImage updates itself with AppImageUpdate and compatible tools: it
  embeds its update information, and each release publishes
  `Lorenz-x86_64.AppImage.zsync` next to it.
- The AppImage ships AppStream metadata (description, links and screenshots),
  shown by software catalogs such as AppImageHub.
- The README opens with a light and dark hero animation of the three wheels.

## 1.2.1 — 2026-10-24

- Keep the KDE Plasma Wayland drag gesture working across KWin updates:
  - Package installations include the KWin extension sources and scripts in
    `/usr/share/lorenz`, and `scripts/install-kwin.sh` works with system-wide
    (`/usr/bin`) as well as user (`~/.local/bin`) installations.
  - On Arch Linux and derivatives, a Pacman hook
    (`/usr/share/libalpm/hooks/90-lorenz-kwin.hook`) automatically rebuilds and
    reloads the KWin extension whenever `kwin` or `lorenz` is upgraded.
  - On KDE Plasma Wayland, the tray companion automatically loads a newly built
    extension revision into KWin, and **Diagnostics** (plus the tray menu)
    reports the KWin gesture state with a one-click **Enable KWin drag gesture**
    action when a rebuild is needed.
  - Remove the redundant `Id` field from `integrations/kwin/metadata.json` so
    KWin 6 loads the plugin without metadata warnings, and clean up obsolete
    `lorenz-*.so` plugin revisions on update.

## 1.2.0 — 2026-10-20

- The batch manager, settings and diagnostics take the Liquid Glass look of the
  wheels: a soft peach, blue and lilac backdrop, glass surfaces and capsule
  buttons, light or dark with the system.
- Lorenz checks GitHub once a day for a newer release and shows how to update
  for the way it was installed (package manager, winget, AppImage, source),
  from the tray and the batch manager. One anonymous request; turn it off in
  Settings.
- New icon matching the frosted-glass wheel of the README and the app: the
  window, the sidebar, the installed icon and the Windows installer use it.
- Standard `cmake --install` rules install the core, the window, the launcher,
  the icon, the license and the KWin pieces; every package uses them.
- `TRADEMARKS.md` and `CONTRIBUTING.md` state how the name and logo may be used
  and how to contribute.
- The Windows installer and the AppImage bundle Qt: they now also ship Qt's
  license (LGPL-3.0) and `THIRD-PARTY-NOTICES.txt`, the licenses of the Rust
  crates linked into Lorenz.

## 1.1.0 — 2026-10-19

### Install and updates

- Fedora 43–45: `sudo dnf copr enable chaostic/lorenz`, rebuilt by Fedora COPR
  from each release.
- Debian 12+ and Ubuntu 24.04+: the Chaos-Tic apt repository
  (chaos-tic.github.io/apt), refreshed every hour from the releases.
- Ubuntu 24.04, 26.04, 26.10: `ppa:chaos-tic/lorenz`, built by Launchpad.
- The AUR package and the PPA follow each release from CI.
- Each release carries `SHA256SUMS`; [docs/VERIFYING.md](docs/VERIFYING.md)
  explains how to check a download.

### Fixes

- Cancelling a conversion, or reaching its time limit, now also stops the
  processes the engine started (LibreOffice's `soffice.bin`, Ghostscript under
  ImageMagick…), not only the engine itself.

### Documentation

- [SECURITY.md](SECURITY.md): how to report a vulnerability privately, the
  threat model and its known limits.
- [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md): what has been verified,
  where and when.
- README: where the name comes from, acknowledgements, official download
  channels, code signing status, and the gaps not closed yet.

## 1.0.0 — 2026-10-19

First release: the Convert, Tools and Actions wheels under the cursor on
Windows 10/11 and KDE Plasma 6.8 (Wayland), file-manager menus elsewhere,
frosted-glass wheel, English and French, Windows installer, Linux packages
(deb, rpm, Arch, AppImage) and the AUR package.
