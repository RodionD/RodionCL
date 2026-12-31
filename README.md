# RodionCL

**English** | [Русский](README.ru.md)

Custom [Calculate Linux](https://www.calculate-linux.org/) Portage overlay, system/user templates, and build & testing scripts for three `amd64` desktop distributions (`calculate-utils 3.8+`, `amd64/20` profiles).

## Distributions

| Profile | Base ISO | Display / WM | Login Manager | Highlights |
| :--- | :--- | :--- | :--- | :--- |
| **`CLDLite`** (`CLDLite/amd64/20`) | `CLD` | KDE Plasma 6 (Qt6-only) | SDDM | Strips Akonadi, KMail/Kontact/KOrganizer, Baloo, GIMP, KTorrent, KRDC; adds `libreoffice-bin`, `zoitechat`, and `media-gfx/krita-bin` (Krita 6 via official AppImage, zero Qt5 packages) |
| **`CLDO`** (`CLDO/amd64/20`) | `CLS` | X11 + OpenBox | `greetd` + `tuigreet` | Classic lightweight X11 desktop: `tint2` (panel + auto-hiding launcher), `jgmenu`, `obmenu-generator`, `spacefm`, `rxvt-unicode`, `qt6ct`, `flameshot`, `nm-applet`, `blueman` |
| **`CLDLWC`** (`CLDLWC/amd64/20`) | `CLS` | Wayland + Labwc | `greetd` + `tuigreet` | Modern lightweight Wayland desktop: `waybar`, auto-hiding bottom dock (`labwc-dock` via `gtk-layer-shell`), `rofi` (Wayland), `foot`, `mako`, `swaybg`/`swaylock`/`swayidle`, `grim`/`slurp`/`swappy`, `pcmanfm-qt`, `featherpad`, `imv`, `nm-applet` |

Both `CLDO` and `CLDLWC` integrate `greetd` + `tuigreet` with Calculate's PAM/session hooks (`/usr/libexec/calculate/greetd-xdm-hook` and `/usr/libexec/calculate/greetd-session`), supporting LiveCD `guest` autologin and automatic Calculate desktop profile creation on first login.

## Custom Ebuilds

This overlay also ships a small set of maintained `EAPI=8` ebuilds:

- [`media-gfx/krita-bin`](media-gfx/krita-bin/) — unpacks the official KDE Krita 6.0.5 AppImage into `/opt/krita` with desktop entries and icons (fast install, avoids building Krita from source and pulls no Qt5).
- [`x11-misc/jgmenu`](x11-misc/jgmenu/), [`x11-misc/gsimplecal`](x11-misc/gsimplecal/), [`x11-misc/obdevicemenu`](x11-misc/obdevicemenu/), [`x11-misc/gxkb`](x11-misc/gxkb/) — supporting utilities for `CLDO`.

## Building an ISO (`cld_custom_build.sh`)

### Prerequisites

Run on a Calculate Linux host with `calculate-utils` builder tools (`cl-builder-prepare`, `cl-builder-update`, `cl-builder-profile`, `cl-builder-image`, `cl-builder-break`), `curl`, and `sha256sum`.

### Usage

Interactive menu:

```bash
./cld_custom_build.sh
```

Non-interactive CLI:

```bash
# Build a full zstd-compressed ISO
./cld_custom_build.sh cldlite
./cld_custom_build.sh cldo
./cld_custom_build.sh cldlwc

# Update the builder chroot without building an ISO (ideal for libvirt testing)
./cld_custom_build.sh cldlwc --no-image

# Dry-run package resolution only (implies --no-image)
./cld_custom_build.sh cldlite --pretend

# Wipe an existing builder container and rebuild from scratch
./cld_custom_build.sh cldo --break
```

### Environment Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `CALC_URL` | `https://ftp.acc.umu.se/mirror/calculate-linux.org/release/` | Calculate Linux release mirror URL |
| `GIT_URL` | `https://github.com/RodionD/RodionCL` | Overlay Git URL passed to `cl-builder-profile` |
| `IMAGE_DIR` | `/var/calculate/linux` | Output directory for generated `.iso` images |
| `COMPRESS` | `zstd` | SquashFS compression algorithm |

The script automatically discovers the latest Calculate release, resumes interrupted ISO downloads, and verifies `SHA256SUMS`.

## Testing Without Building an ISO (`test_libvirt_boot.sh`)

Instead of spending time compressing an ISO on every template tweak, you can boot a `cl-builder` rootfs directly inside QEMU/KVM via `libvirt` and `virtiofs`.

### Prerequisites

- `app-emulation/libvirt` (`virsh`), `app-emulation/qemu`, `app-emulation/virtiofsd`
- A SPICE/VNC client such as `virt-viewer` or `virt-manager`

### Usage

```bash
# 1. Update builder rootfs without creating an ISO
./cld_custom_build.sh cldlwc --no-image

# 2. Boot the rootfs in libvirt (uses a temporary overlayfs — builder dir stays untouched)
./test_libvirt_boot.sh cldlwc

# Boot without LiveCD autologin (to test SDDM / tuigreet login screen)
./test_libvirt_boot.sh cldlwc --no-autologin

# Custom VM resources
./test_libvirt_boot.sh cldlite --ram 6144 --vcpus 4

# Stop VM and unmount temporary overlayfs
./test_libvirt_boot.sh cldlwc --cleanup

# Preview generated libvirt domain XML without starting a VM
./test_libvirt_boot.sh cldlwc --dry-run
```

By default, `test_libvirt_boot.sh` mounts the builder rootfs read-only beneath a temporary `overlayfs` in `/tmp/cl-libvirt-<id>/`, pre-enables `NetworkManager`, and injects a throwaway LiveCD autologin init hook so the VM behaves like a booted Live ISO without modifying your builder environment.

## `CLDLWC` (Labwc / Wayland) Quick Reference

| Action | Shortcut / Trigger |
| :--- | :--- |
| Application menu (`rofi`) | `Menu` button, `Win+D`, or `Alt+F2` (`Esc` or right-click to close) |
| Power / Session menu | `Power` button or `Win+Shift+E` |
| Terminal (`foot`) | `Win+Enter` or `Ctrl+Alt+T` |
| File manager (`pcmanfm-qt`) | `Win+E` |
| Lock screen (`swaylock`) | `Win+L` |
| Screenshot (full / region → `swappy`) | `Print` / `Shift+Print` |
| Switch keyboard layout | `Alt+Shift` |
| Desktop root menu | Right-click on empty desktop |
| Bottom launcher dock (`labwc-dock`) | Hover mouse at bottom center edge (auto-hides on leave) |
| Switch workspaces | `Win+1..4` or `Ctrl+Alt+Left/Right` |

## Downloads

Latest prebuilt ISO images are published on Cloudflare R2 under permanent URLs:

- **Download page:** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/index.html
- **CLDLite (Plasma 6):** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/cldlite-latest-x86_64.iso
- **CLDO (OpenBox / X11):** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/cldo-latest-x86_64.iso
- **CLDLWC (Labwc / Wayland):** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/cldlwc-latest-x86_64.iso
- **SHA256 checksums:** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/SHA256SUMS

## Publishing ISOs (`publish_iso.sh`)

ISO publishing is kept completely separate from `cld_custom_build.sh`. `publish_iso.sh` handles two targets:

- **Cloudflare R2** (via `rclone`): uploads **only the latest** ISO per profile under stable `<profile>-latest-x86_64.iso` names (+ `.DIGESTS`, `.list`, `SHA256SUMS`, and `index.html` showing the actual build date) using `--delete-before` to stay within the 10 GB free storage tier.
- **Synology NAS** (optional, via `rsync`): archives **dated** ISOs (`<profile>-<YYYYMMDD>-x86_64.iso` + sidecars) to either a local SMB/NFS mount or an SSH target and keeps the newest `NAS_KEEP` copies (default: `4`) per profile, pruning older images automatically.

```bash
# 1. Configure rclone remote named "r2" (S3 -> Cloudflare R2)
rclone config

# 2. Create local config (outside git)
cp publish_iso.env.example ~/.config/rodioncl-publish.env
chmod 600 ~/.config/rodioncl-publish.env

# 3. Preview what will be uploaded/pruned
./publish_iso.sh --dry-run

# 4. Publish to both R2 and NAS (or use --r2-only / --nas-only)
./publish_iso.sh
```

## Repository Structure

```text
.
├── cld_custom_build.sh        # Automated cl-builder ISO build script
├── test_libvirt_boot.sh       # Direct virtiofs+overlayfs libvirt VM test runner
├── publish_iso.sh             # Standalone R2 (latest) & NAS (keep N) publisher
├── publish_iso.env.example    # Example config for publish_iso.sh
├── metadata/                  # Portage overlay metadata (layout.conf)
├── media-gfx/krita-bin/       # Krita 6 AppImage binary ebuild
├── x11-misc/                  # Auxiliary X11 ebuilds for CLDO
└── profiles/
    ├── profiles.desc          # Registered CLDO, CLDLWC, CLDLite profiles
    ├── CLDO/                  # OpenBox (X11) profile & package.*
    ├── CLDLWC/                # Labwc (Wayland) profile & package.*
    ├── CLDLite/               # Plasma 6 Lite profile & package.*
    └── templates/
        ├── 2_ac_install_merge/    # Package-merge system templates (greetd, display-manager, desktop entries)
        ├── 3_ac_install_live/     # Live/system setup templates (greetd, labwc-appmenu/powermenu/dock)
        ├── 6_ac_desktop_profile/  # Per-user desktop configs (OpenBox, Labwc, Waybar, Rofi, Foot, Mako, Plasma 6)
        └── 6_ac_update_sync/      # Distribution @world package lists (cldlite, cldo, cldlwc)
```
