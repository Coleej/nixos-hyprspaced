# AGENTS.md — NixOS Hyprspace Configuration

## Overview

Flake-based NixOS configuration with Hyprland (Wayland compositor), Home Manager, and sops-nix
secrets. Four hosts are defined in `flake.nix`'s `hosts` attrset: `x1`, `thinkpad`, and
`amd-workstation` (Hyprland desktops) and `wsl` (headless NixOS-WSL, terminal-only) — more can be
added the same way. **`thinkpad` is decommissioned for now**: its config is kept and still builds,
but the machine isn't in use.

> **⚠️ Always build the host you are physically on.** The `--flake .#<host>` fragment must be the
> current machine's hostname (`$(hostname)`), never a hardcoded name. Building another host's config
> on this machine applies the wrong `hardware-configuration.nix` and can break the running system —
> running `sudo nixos-rebuild switch --flake .#x1` on `amd-workstation` has crashed it. Derive the
> host with `$(hostname)` before every build/switch (see **Build / Eval Commands**).

The desktop shell is switchable via the `hyprspace.shell` enum (`"waybar"` | `"dankshell"`), set in
`modules/shared/default.nix`. DankMaterialShell (DMS) replaces waybar, wofi, dunst, hyprpaper,
hyprlock, and hypridle. See the **Desktop shell switch** section below.

`makeHostConfig` supports two optional per-host flags in the `hosts` attrset: `wsl = true` adds
`nixos-wsl.nixosModules.default` and omits the `hypr-binds` and `dms` HM modules; `homeModule`
selects the Home Manager entrypoint (default `./home.nix`; WSL uses `./home-wsl.nix`).

**Repo structure:**
```
hyprspace/
├── flake.nix                  # Flake inputs (nixpkgs, home-manager, hyprland, hypr-binds, sops-nix, dms) + hosts attrset
├── hosts/
│   ├── x1/                    # Active laptop (Intel Iris Xe, no dGPU)
│   │   ├── system.nix          # Host NixOS config (imports modules/shared)
│   │   ├── hardware-configuration.nix
│   │   └── monitors.lua        # Per-host monitor layout
│   ├── thinkpad/              # Decommissioned for now — same layout as x1, kept buildable
│   ├── amd-workstation/
│   │   ├── system.nix          # Same as x1, plus hyprspace.hyprland.amd.enable + hyprspace.gaming.enable
│   │   ├── hardware-configuration.nix
│   │   └── monitors.lua
│   └── wsl/
│       └── system.nix          # Headless NixOS-WSL host (no hardware-configuration.nix, no bootloader/kernel)
├── modules/
│   ├── shared/                # NixOS modules, options under hyprspace.<name>
│   │   ├── default.nix         # hyprspace.enable gate + hyprspace.shell switch + default sub-option wiring
│   │   ├── user.nix            # User creation (hyprspace.user.*)
│   │   ├── desktop.nix         # greetd+tuigreet, portals, fonts, Wayland session vars, greeter user
│   │   ├── hyprland.nix        # Hyprland + hyprpaper/hyprlock/hypridle systemd services (off when dankshell)
│   │   ├── waybar.nix          # Waybar systemd service + config install
│   │   ├── dankshell.nix       # DankMaterialShell system integration (accounts-daemon, geoclue2, upower)
│   │   ├── services.nix        # openssh, tlp, pam keyring
│   │   ├── system.nix          # Kernel, zram, fstrim, Nix GC, power management
│   │   ├── packages.nix        # base/desktop/dev package groups
│   │   ├── gaming.nix          # Steam, Gamescope, gamemode (amd-workstation only)
│   │   └── android.nix         # Android Studio / SDK
│   └── home/                  # Home Manager modules, plain HM options (no hyprspace.* namespace)
│       ├── default.nix         # Desktop HM entrypoint (imports below) + session vars/path
│       ├── packages.nix        # home.packages (CLI + GUI apps: firefox (wrapped: Sync theme lock), obsidian, etc.)
│       ├── shell.nix           # Fish + Starship prompt + fzf + direnv (shared by desktop + WSL)
│       ├── desktop.nix         # GTK theme, alacritty, wofi (gated by shell), hypr-binds, writes shell.lua, installs configs/* via home.file
│       ├── dankshell.nix       # programs.dank-material-shell (gated by osConfig hyprspace.dankshell.enable)
│       ├── services.nix        # netrc activation script, gnome-keyring + nextcloud user services
│       ├── secrets.nix         # sops age key + secret declarations (desktop)
│       ├── git.nix, email.nix  # git config (shared), Proton Mail Bridge
│       ├── opencode.nix        # programs.opencode (shared) — package + opencode.json/tui.json on all hosts; hermes provider apiKey via sops {file:...}
│       ├── wsl.nix             # Headless WSL HM entrypoint — imports packages-wsl/shell/git/secrets-wsl/taskwarrior/opencode
│       ├── packages-wsl.nix    # Curated headless CLI/dev packages (no GUI)
│       ├── secrets-wsl.nix     # sops wiring for WSL — taskchampion_secret, anthropic_api_key_wsl, hermes_api_server_key
│       └── taskwarrior.nix     # Taskwarrior 3 + taskchampion sync (shared by desktop + WSL; secret injected at activation, palette via configs/taskwarrior/adaptive.theme)
│       # wsl skips qmd-mcp.nix (no GPU passthrough) — its Claude Code qmd MCP server
│       # runs natively on the Windows host instead, via Task Scheduler (outside Nix).
│       # Those Windows tasks launch via a wscript.exe .vbs wrapper (WshShell.Run with
│       # windowStyle=0), not `powershell.exe -WindowStyle Hidden`: PowerShell/node.exe
│       # are console-subsystem binaries that flash a window before hiding it — only
│       # wscript.exe suppresses the window at process-creation time. Scripts live in
│       # %LOCALAPPDATA%\qmd\ on the Windows host.
├── configs/                   # Dotfiles installed by modules/home/desktop.nix or the hyprspace-setup service
│   ├── hyprland.lua            # Base Hyprland config (hl.* Lua API); branches on shell via shell.lua
│   ├── autostart.lua           # exec-once; waybar-only bits gated on shell
│   ├── keybinds.lua            # Keybindings; shell-specific launcher/lock/media keys
│   ├── window-rules.lua
│   ├── animations.lua
│   ├── hyprpaper-default.conf  # Template, __WALLPAPER__ substituted at activation (waybar stack)
│   ├── hyprlock-default.conf   # Template, __WALLPAPER__ substituted at activation (waybar stack)
│   ├── hypridle-default.conf   # waybar stack
│   ├── wofi-style.css
│   ├── firefox/
│   │   └── user.js               # Material Fox prefs; installed into the default profile by the
│   │                             # installFirefoxMaterialFox hook in modules/home/dankshell.nix
│   ├── taskwarrior/
│   │   └── adaptive.theme      # Background-free colour theme (readable on light + dark terminals), included by modules/home/taskwarrior.nix
│   └── waybar/
│       ├── config.json         # x1, thinkpad (has battery)
│       ├── config-amd-workstation.json  # (no battery module — see hosts/*/system.nix comment)
│       └── base.css, cyberpunk.css, catppuccin-*.css  # Theme variants; active theme selected via
│                                                        # hyprspace.waybar.stylePath in each host's
│                                                        # system.nix (currently cyberpunk.css)
├── scripts/
│   ├── hyprland/               # brightness.sh, show-keybindings.sh
│   ├── waybar/                 # waybar-dunst.sh, waybar-mpris.sh, waybar-public-ip.sh
│   └── rofi-brightness.sh
├── docs/
│   ├── firefox-dms-theme-repair.md  # Manual runbook: Firefox stopped following DMS light/dark
│   └── dev/dms-theme-sync.md        # Full DMS theme-sync investigation, plan, test harness
├── secrets/secrets.yaml       # sops-encrypted secrets (edit with `sops secrets/secrets.yaml`)
├── .sops.yaml                 # age recipient key used to encrypt secrets/secrets.yaml
├── wallpapers/default.jpg     # Placeholder — replace with your wallpaper
├── .githooks/pre-commit       # Auto-formats staged .nix files with alejandra
├── home.nix                   # Desktop HM entrypoint → modules/home/default.nix (username/homeDirectory/stateVersion)
├── home-wsl.nix               # WSL HM entrypoint → modules/home/wsl.nix
└── flake.lock
```

## Build / Eval Commands

> **⚠️ Derive the host, never hardcode it.** The flake builds one config per machine, and the
> `--flake .#<host>` fragment must match *this* machine's hostname, or you apply another host's
> hardware configuration to the running system. Always set it first:
>
> ```bash
> HOST="$(hostname)"   # e.g. amd-workstation, x1, wsl
> ```
>
> Then reference `.#$HOST` in every command below.

### Evaluate the full configuration
```bash
# System config
nix eval .#nixosConfigurations.$HOST.config.system.build.toplevel --json

# Home Manager user config
nix eval .#nixosConfigurations.$HOST.config.home-manager.users.cody --json
```

### Build and apply
```bash
# Dry-run / type-check
sudo nixos-rebuild dry-activate --flake .#$HOST

# Apply (system + Home Manager - use this!)
sudo nixos-rebuild switch --flake .#$HOST

# Build only (no switch)
nixos-rebuild build --flake .#$HOST

# There is deliberately no Home Manager-only target. HM is embedded in the
# NixOS module (useGlobalPkgs/useUserPackages), so it activates as part of
# `nixos-rebuild switch` (home-manager-cody.service). A standalone activation
# would drift from the system generation until the next switch/boot; use
# `dry-activate` or `build` above to check changes without applying them.
```

### Formatting / Linting
```bash
# Format all .nix files (alejandra — idempotent, no-conflict formatting)
nix run nixpkgs#alejandra -- .

# Lint with statix (static analysis for Nix)
nix run nixpkgs#statix -- fix --mode=clippy ./modules/shared/*.nix

# Check formatting
nix run nixpkgs#alejandra -- --check .
```

### Single-file eval (useful for debugging a specific Nix expression)
```bash
nix eval --file ./modules/shared/hyprland.nix --apply 'x: x.options.hyprspace.hyprland' 2>/dev/null
```

## Code Style Guidelines

### General Conventions
- **Flakes-first**: Always use flakes. No `niv` or channel-based approaches.
- **Modular structure**: System config in `hosts/<name>/system.nix`, reusable NixOS logic in
  `modules/shared/` (under the `hyprspace.*` option namespace), reusable Home Manager logic in
  `modules/home/` (plain HM options, imported via `home.nix`), shared dotfile configs in `configs/`.
- **Multi-host**: Host-specific data (username, groups, hostname, monitor config) lives in
  `flake.nix` (`hosts` attr) and `hosts/<name>/system.nix` + `hosts/<name>/monitors.lua`.
  Shared modules have no host-specific values baked in.
- **State version**: Always set `stateVersion` to the NixOS release actually in use (currently `"25.11"` for both `system.stateVersion` and `home.stateVersion`); don't bump casually.

### Nix Language Style
- **Formatter**: `alejandra` (idempotent). Run before committing.
- **Indentation**: 2 spaces.
- **Attribute ordering**: Alphabetical within attribute sets, or logical (imports first).
- **Imports**: Single `imports = []` at top of each module.
- **Package references**: Always `pkgs.<name>`. Avoid `with pkgs;` at top level.
- **Quotes**: Double quotes for strings; single quotes only where needed.
- **Error handling**: No `|| true` or silent failures. Nix is declarative — fail loudly.

### Naming Conventions
- **Module prefix**: `hyprspace.<submodule>` for NixOS modules only (e.g., `hyprspace.hyprland`,
  `hyprspace.waybar`, `hyprspace.gaming`). Home Manager modules under `modules/home/` use plain
  `programs.*`/`home.*`/`services.*` — no namespace indirection.
- **Option names**: `lowerCamelCase` (matches NixOS convention).
- **File names**: `kebab-case.nix` for modules.
- **Host names**: `x1`, `thinkpad` (decommissioned for now), `amd-workstation`, `wsl`. Add more the same way in `flake.nix`.

### Nixpkgs Usage
- **Package sets**: Always `pkgs.<name>`. No bare package names.
- **Unfree packages**: Set `nixpkgs.config.allowUnfree = true` only in `hosts/<name>/system.nix`.
- **Overlays**: Define in `flake.nix` if you need custom packages.

### Module System
- **Module args**: Prefer `{ config, pkgs, lib, ... }` as the function signature.
- **Enable toggles**: Every `modules/shared/` submodule has a `hyprspace.<name>.enable` option.
- **User info**: Shared via `hyprspace.user.<field>` options (defined in `modules/shared/user.nix`).
  Host-specific values set in `flake.nix` (hosts attr) and passed to `hosts/<name>/system.nix`.

### Home Manager
- **User packages**: Add to `home.packages` in `modules/home/packages.nix`, not `environment.systemPackages`.
- **Shell integration**: Fish config lives in `modules/home/shell.nix` (`programs.fish.interactiveShellInit`); prompt via `programs.starship`, fuzzy search via `programs.fzf`.
- **Secrets**: Never hardcode secrets. Declare them in `modules/home/secrets.nix` and encrypt values
  in `secrets/secrets.yaml` with `sops` (age key at `~/.config/sops/age/keys.txt`); reference the
  decrypted path via `config.sops.secrets.<name>.path`.

## Desktop shell switch

The desktop shell stack is selected by **`hyprspace.shell`** (`"waybar"` | `"dankshell"`, default
`"waybar"`), currently set to `"dankshell"` in `modules/shared/default.nix`. One line flips both
desktops; a host can override with `lib.mkForce`.

- **NixOS side**: `modules/shared/default.nix` derives `hyprspace.waybar.enable` /
  `hyprspace.dankshell.enable` from the enum (both `lib.mkDefault`). `modules/shared/dankshell.nix`
  wires system integration (accounts-daemon, geoclue2, upower — all `mkDefault`). The
  hyprpaper/hypridle/hyprlock systemd user services in `modules/shared/hyprland.nix` are gated off
  when dankshell is active.
- **HM side**: `modules/home/dankshell.nix` enables `programs.dank-material-shell` (dms flake HM
  module, imported in `flake.nix` for non-WSL hosts) when `osConfig.hyprspace.dankshell.enable`.
  DMS settings/session are otherwise unmanaged — tweak in the GUI. The exception is the
  light/dark schedule: the `manageDmsThemeSchedule` activation hook merges it into the existing
  `~/.local/state/dms/session.json` on every activation (18:00 → 06:00, `themeModeAutoMode` and
  `nightModeAutoMode` both `time`, `themeModeShareGammaSettings` true, so one clock drives the
  theme and gamma/night mode). It also seeds `isLightMode` with the mode the schedule calls for
  *at activation time*, so a boot during the day does not inherit the previous night's dark mode.
  The seed alone is not enough on DMS 2.1.2: its theme.auto backend is constructed `Enabled=false`
  and reports `isLight=false` (dark) until the shell enables it and triggers a recompute. The shell
  applies that stale snapshot at login, and `updateStateWithValues` only notifies subscribers on
  *change*, so the corrected light value is never re-delivered — on x1 (2026-12-03) a 12:53 login
  painted light, went dark 1s later, and stayed dark with `theme.auto.getState` already saying
  `isLight: true`. The `dms-theme-reconcile` user unit therefore re-asserts the scheduled mode
  (same 18:00 → 06:00 clock) once DMS answers, and keeps correcting for ~12s of shell uptime so a
  late stale push is repaired. A rebuild cannot fix an already-running shell (DMS does not re-read
  `session.json`); run `systemctl --user start dms-theme-reconcile` or `dms ipc call theme light`.
  The unit is `WantedBy` `dms.service` **only** — never `graphical-session.target` directly. Login
  still reaches it: the target starts `dms.service`, which wants the reconcile unit and is ordered
  before it (the unit needs `After=dms.service`), and a manual `systemctl --user restart dms`
  re-fires it through the same link. Adding the target as a second `WantedBy` closes an ordering
  loop (target → reconcile → dms → target) because targets wait for everything they want; systemd
  resolved it by deleting `dms.service/start`, so DMS did not launch at login at all (x1,
  2026-12-11). The script debounces duplicate runs with a 30s cooldown stamp in
  `$XDG_RUNTIME_DIR` (cleared every boot, so it never suppresses a genuine later run) and logs
  whenever it actually has to correct a stale mode, so the journal shows whether the race fired on
  a given login instead of needing to be inferred from run duration. The hook is a merge, not `programs.dank-material-shell.session`, so DMS
  keeps ownership of the file and wallpaper/dock/history stay editable. DMS does not notice an
  external atomic replace, so after changing the hours run `systemctl --user restart dms` (or
  re-login). Location mode is
  deliberately avoided: the NixOS geoclue2 module emits no `[ip]` source and DMS's
  `ip-api.com` fallback gets 403 from Go's default User-Agent, leaving the backend at (0, 0) —
  whose "sunset" is 11:36 CST, so the theme flipped to dark at noon.
- **Lua side**: `modules/home/desktop.nix` writes `~/.config/hypr/shell.lua` (just
  `return "<shell>"`). `keybinds.lua`, `autostart.lua`, and `hyprland.lua` branch on it
  (launcher/lock/media keys, dunst/hypridle/tray applets, DMS layer rule + `dms.*` requires).
  The dms.* requires are `pcall`-guarded because DMS generates them after first login.
- **Waybar stack preservation**: hosts keep their `hyprspace.waybar` configPath/stylePath/scriptsDir
  values without `enable = true`, so flipping back to `"waybar"` restores the full old stack.

The DMS flake input is `github:AvengeMedia/DankMaterialShell/stable`. first build compiles the
`dms` Go CLI from source (a few minutes). `dux-gop` (system monitoring; binary still named `dgop`) comes from nixpkgs;
quickshell 0.3.1+ from nixpkgs is used.

## DMS application theming

DMS drives light/dark from one place. On theme switch (and wallpaper change) it rewrites
`org.gnome.desktop.interface color-scheme` and re-runs matugen, regenerating per-app
theme files. Applications pick these up at different rates.

**Home Manager must not pin any key DMS owns.** On the dankshell stack
`modules/home/desktop.nix` sets `gtk.theme = null` and `gtk.colorScheme = null` so HM emits
neither `color-scheme` nor `gtk-theme`, and `modules/home/dankshell.nix` adds `pkgs.adw-gtk3`.
Re-asserting either key makes the desktop fight itself and revert on every activation
(upstream `AvengeMedia/DankMaterialShell#2786`). GTK3 resolves its theme name only from
`~/.config/gtk-3.0/settings.ini`, never gsettings, so the name is pinned via
`gtk3.extraConfig` — which HM merges into settings.ini *only*.

| App | Picks up changes | Requires |
| --- | --- | --- |
| GTK4 / libadwaita | live | nothing (follows the gsettings key) |
| GTK3 (Evolution) | on restart if already running | `pkgs.adw-gtk3` + **Apply GTK Colors** in DMS settings |
| Neovim | live (fs_event watcher re-sources on change) | `matugenTemplateNeovim` toggle + `AvengeMedia/base46` |
| Firefox (Material Fox) | live | see below — **requires the "System theme — auto" built-in theme**; any other theme (or a Firefox Color theme) pins the scheme |
| Alacritty | live | nothing (imports `dank-theme.toml`) |
| opencode (TUI) | live after the sync hook rewrites `cli.json` | `opencode-theme-sync.path` in `modules/home/dankshell.nix` — Alacritty implements no mode 2031 |
| Telegram | live | `telegram-themed` wrapper forces `QT_QPA_PLATFORMTHEME=xdgdesktopportal`; **Auto-night mode** must be on in Settings → Chat Settings |

opencode resolves light/dark from the terminal palette once at startup, so Alacritty's colour
reload alone never reaches a running TUI. SIGUSR2 is wired to a theme refresh in opencode 2.2.5,
but that refresh does not re-query the terminal (no OSC 11 query follows the signal), so poking a
TUI does not change its mode — that was the previous implementation and it silently did nothing.
What does work live is `cli.json`: opencode hot-reloads it and re-themes when `theme.mode` changes.
`opencode-theme-sync.path` watches `~/.config/alacritty/dank-theme.toml`, and its oneshot derives
light/dark from that theme's `[colors.primary] background` luminance (Rec. 601 — `299r+587g+114b >
128000`, the exact test opentui runs at startup) and merges `theme.mode` into
`~/.config/opencode/cli.json`.

`cli.json` is app-owned and created **lazily**: opencode writes it only when a CLI setting changes
from the TUI, or as the target of the V1 `tui.json`/`kv.json` migration, and its startup path
creates nothing when there is nothing to migrate. On a host where the settings dialog was never
opened the file simply does not exist — that was a silent no-op from the day the hook shipped on
`x1`, since the original version exited early on a missing file. The hook now bootstraps it
(unless a V1 `tui.json`/`kv.json` is still waiting, because `cli.json`'s existence is what makes
opencode skip that migration); once it exists the hook merges with jq, never replaces, and writes
in place (truncate + rewrite) because the live reload was verified against an in-place write, not
an atomic rename. Setting `light`/`dark` also sets the theme store's `lock`, which is why opencode
stops following the terminal on its own — harmless here, since the hook re-asserts the mode on
every switch. The unit also runs at login, so it self-heals a reset or deleted `cli.json`
(`docs/dev/opencode-live-theme-and-terminal-options.md`).

Telegram's Auto-night mode follows `QStyleHints::colorScheme()`, not gsettings directly. On
Hyprland Qt picks the generic platform theme, whose scheme is `Unknown`, and Telegram's own
pre-Qt-6.5 portal watcher is compiled out in the 7.x build — so the setting never saw a DMS
switch. `modules/home/packages.nix` wraps Telegram with
`QT_QPA_PLATFORMTHEME=xdgdesktopportal`: that platform theme reads
`org.freedesktop.appearance color-scheme` (the portal maps it from the same
`org.gnome.desktop.interface color-scheme` key DMS writes) and emits
`QStyleHints::colorSchemeChanged` on each change. Telegram then toggles between its day and
night themes live. The preference itself lives in Telegram's encrypted `tdata`, so the Nix
wrapper can only supply the signal — Auto-night mode still has to be on in the GUI.

### How GTK3 gets its colours

`gtk.sh` copies `adw-gtk3` and `adw-gtk3-dark` into `~/.local/share/themes` and appends a
`/* BEGIN DMS OVERRIDE */` block of `@define-color` rules to the end of the stylesheets, where
they win the cascade. It patches per mode: light mode fills `adw-gtk3/gtk.css`, dark mode
fills `adw-gtk3/gtk-dark.css`.

HM pins `gtk-theme-name=adw-gtk3` and deliberately does **not** set
`gtk-application-prefer-dark-theme`, so GTK 3.24.22+ selects `gtk-dark.css` from the portal
color-scheme. One static name therefore covers both modes and needs no watcher — **provided
the name stays `adw-gtk3`**. Pointing it at `adw-gtk3-dark` breaks light mode, because
`gtk.sh` patches that directory's `gtk.css` with *light* colours.

**adw-gtk3 and the global CSS import are mutually exclusive.** Without adw-gtk3, DMS falls back
to injecting `@import url("dank-colors.css")` into `gtk-3.0/gtk.css`. But `gtk.sh apply` calls
`ensure_user_adw_gtk3` first, which re-copies adw-gtk3 from `XDG_DATA_DIRS` on every run, so
while the package is installed the fallback can never win — and a later **Apply GTK Colors**
deletes the import again. Pick one route; do not mix them.

GTK3 parses and caches CSS at startup, so an already-running app needs a restart to repaint
after a switch.

### Per-host setup that does NOT come from Nix

Four steps are machine-local and must be repeated on each new host. Nothing here is
managed by the flake, and DMS settings in particular are per-machine:

1. **DMS → Settings → Theme & Colors → Apply GTK Colors.** Installs `pkgs.adw-gtk3` via
   Nix, but DMS still has to copy and patch it into `~/.local/share/themes`. Without this
   GTK3 apps get colours only on restart; with it they follow live. This is what makes
   Evolution track the desktop.
2. **DMS → Settings → Theme & Colors → neovim template toggle.** Defaults to `false`
   (`SettingsData.qml`), so `~/.config/nvim/colors/dms.lua` and the lualine theme are not
   generated until it is on. Can also be set without the GUI:
   `dms ipc call settings set matugenTemplateNeovim true`.
3. **Firefox Material Fox extract.** A one-time manual install; the assets are not vendored
   in this repo. Firefox's profile dir is `~/.config/mozilla/firefox/<random>.default` —
   note this is **not** `~/.mozilla` as the DMS docs state, which is stale for Firefox 158:

   ```bash
   # Default=1 comes *after* Path= within its block, so capture Path and only
   # print once Default=1 is seen -- matching /^Default=1/ before Path= never fires.
   PROFILE=$(awk '/^\[/{p="";next} /^Path=/{p=substr($0,6)} /^Default=1/{if(p!=""){print p;exit}}' \
     ~/.config/mozilla/firefox/profiles.ini)
   PROFILE=~/.config/mozilla/firefox/$PROFILE
   curl -sSL -o /tmp/chrome.zip \
     https://github.com/edelvarden/material-fox-updated/releases/download/v2.0.0/chrome.zip
   unzip -oq /tmp/chrome.zip -d "$PROFILE"
   rm -f "$PROFILE/chrome/theme-material-blue.css"
   ln -sf ~/.config/DankMaterialShell/firefox.css "$PROFILE/chrome/theme-material-blue.css"
   ```

   The symlink matters: `configs/firefox/user.js` (installed automatically into the default
   profile by the `installFirefoxMaterialFox` activation hook) only sets prefs. Without the
   extracted assets there is no Material Fox theme at all.
4. **Telegram → Settings → Chat Settings → Auto-night mode → On.** The Nix wrapper only
   supplies the system colour-scheme signal; the follow-the-system preference lives in
   Telegram's encrypted `tdata`. It defaults to on, so verify it after a fresh install or if
   Telegram stops switching.

### Firefox profile gotchas

- **Firefox stopped following DMS after a rebuild or on a fresh host?** The profile is
  machine-local state that Nix cannot manage; follow the ordered manual repair runbook at
  `docs/firefox-dms-theme-repair.md`. Do not improvise profile surgery outside its list.
- **`extensions.webextensions.uuids` is load-bearing.** Each extension's data lives in
  `storage/default/moz-extension+++<uuid>` and that pref is the only pointer to it. If it is
  ever lost, Firefox assigns fresh uuids, orphans every storage directory, and **all
  extensions silently lose their settings, tokens and logins while still reporting as
  enabled in `about:addons`**. Never delete `prefs.js` on a profile with extensions.
  The UUIDs are per-machine, so they are deliberately *not* in `configs/firefox/user.js`;
  the activation hook instead preserves whatever map the destination profile already has.
  To rebuild a lost map, pair each extension ID with the UUID of an existing
  `moz-extension+++` storage directory.
- **The active built-in theme must stay "System theme — auto".** Any other theme
  (`firefox-compact-*`, AMO themes, a Firefox Color theme) pins `prefers-color-scheme` and
  ignores the desktop. **Firefox Sync syncs the theme choice and enables the incoming theme
  locally**; another device once flipped this profile to compact-dark, and a hand-edit of
  `extensions.json` then left `addonStartup.json.lz4` (the add-on startup cache, what
  startup actually trusts) stale, so Firefox kept starting dark. Recovery: quit Firefox,
  move `<profile>/addonStartup.json.lz4` aside, start Firefox — the cache rebuilds from
  `extensions.json`. It is a cache; extension storage and UUIDs are untouched. Sync is
  now prevented from re-flipping it by `lockPref("services.sync.prefs.sync.extensions.activeThemeID",
  false)` in the firefox wrapper's autoconfig (`modules/home/packages.nix`; a user.js
  false is cleared mid-sync, hence the lock). Never hand-edit `extensions.json`; switch
  themes in about:addons → Themes. The manual light/dark/device control there writes
  `ui.systemUsesDarkTheme` (note: `widget.*` and `extensions.systemTheme.update.enabled`
  are dead pref names — don't use them). Full story: `docs/dev/dms-theme-sync.md`.
- **A second launch shows "Firefox is already running, but is not responding"** instead of a new
  window (SUPER+SHIFT+RETURN and the launcher both look dead while Firefox works fine)? Firefox
  resolves its default profile root to `~/.mozilla/firefox` when that path exists and to
  `~/.config/mozilla/firefox` otherwise, and its single-instance D-Bus name is
  `org.mozilla.firefox.<base64 of the resolved profile path>`. Creating the legacy link *while*
  Firefox is running therefore changes the name new launches ask for, so they find no instance,
  see the profile lock still held, and show that dialog. `modules/home/dankshell.nix`
  (`ensureFirefoxProfileRoot`) now creates `~/.mozilla/firefox -> ~/.config/mozilla/firefox` at
  activation so the path is fixed before the first launch; the opentracker wrapper keeps the same
  link as an on-demand fallback. If it ever flips anyway, a single Firefox restart re-registers
  the name and fixes the session (nothing else — profile data, tabs and extension storage — moves).
- **Home Manager activation has a minimal PATH** — no `awk`, `grep` or `sed`. Activation
  scripts here must use bash builtins plus coreutils, and must escape `${...}` as `''${...}`
  to survive Nix interpolation inside indented strings.

## AI usage tracker (DMS widget + CLI)

The desktop AI usage tracker (currently OpenCode Go) is managed by
`modules/home/usage-tracker.nix` behind a single enum: `programs.usageTracker.backend`
(`"opentracker"` default | `"none"`). The backend declares its CLI package(s) in `home.packages`
and its DMS widget under `programs.dank-material-shell.plugins`; swapping to a different tracker
later means adding an entry to the `backends` attrset and flipping the enum. The plugin is
declared with only `src`, so `plugin_settings.json` (including the legacy `opencodeGoUsage`
entry) stays unmanaged and enabling the widget remains a GUI step (Settings → Plugins).

Authentication and enabling are **manual** and never Nix-managed: `opentracker login opencode`
(browser cookie → gnome-keyring) from a terminal, then enable **OpenTrackerBar** in DMS and add
it to a bar. See `docs/dev/opentracker.md` for the full plan, pinned revisions, and validation.
The older `opencodeGoUsage` plugin (Go-only, manually cloned into `~/.config/dms/plugins/`) is
superseded by opentracker's Go provider; leave it installed but disable it in the GUI if you want
only the new widget.

Gotchas, discovered on `x1` (2026-11-13):

- **The login is invisible under DMS's default Plugins filter.** Nix installs the plugin
  without an `enabled` entry in `plugin_settings.json`, and the installed-plugins page caches
  `pluginViewFilter: "enabled"`, so a disabled plugin is filtered out and can't be toggled on.
  Set the filter to **All** first (or enable via `plugin_settings.json` + `dms ipc call
  plugin-scan rescan openTrackerBar`).
- **Enabling the plugin does not put a widget on a bar.** The bar keeps its own widget id list;
  a stale `opencodeGoUsage` entry renders nothing once that plugin is disabled. Replace it with
  `openTrackerBar` in Settings → Dank Bar → Widgets.
- **`opentracker login opencode` needs a legacy cookie path.** Its kooky v0.2.9 Firefox finder
  only scans `~/.mozilla/firefox` (and snap/esr variants); Firefox 158+ uses
  `~/.config/mozilla/firefox`. The `opentracker` in `home.packages` is therefore a
  `writeShellScriptBin` wrapper (`modules/home/usage-tracker.nix`) that creates
  `~/.mozilla/firefox -> ~/.config/mozilla/firefox` on demand before exec'ing the real CLI, so
  no per-host manual setup is needed. It only links when the XDG profile exists, so it can never
  dangle or shadow a real legacy profile tree. If the import still fails, check the shim and
  re-run with `-v`.
- **`opentracker login opencode` fails right after signing in ("no OpenCode session cookies found").**
  The `__Host-console_session` cookie lands in Firefox's `cookies.sqlite-wal` and isn't checkpointed
  into the main `cookies.sqlite` yet; kooky reads Firefox through a 2018 pure-Go SQLite driver
  (`github.com/go-sqlite/sqlite3`) that has no WAL support, so the just-written cookie is invisible
  (`-v` shows "Found N cookies for opencode.ai" but "missing nonempty __Host-console_session cookie").
  Fix: quit Firefox cleanly (the WAL checkpoints on exit; the cookie is persistent, not a session
  cookie, so it survives), then re-run `opentracker login opencode`.
- **The plugin card shows `repository does not exist`.** DMS's update checker opens the plugin
  dir as a git repo; a Home Manager store symlink has no `.git`, so `go-git` returns
  `ErrRepositoryNotExists`. Cosmetic: the plugin is loaded and updates come from the pinned
  revision in the flake, not from DMS.

## Adding a New Host

1. Add entry to `flake.nix` `hosts` attr:
   ```nix
   workstation = {
     user = {
       name = "alice";
       group = "users";
       home = "/home/alice";
       description = "Alice";
       extraGroups = [ "libvirtd" ];
     };
   };
   ```

2. Create directory and copy hardware config:
   ```bash
   mkdir -p hosts/workstation
   cp hosts/x1/hardware-configuration.nix hosts/workstation/
   cp hosts/x1/monitors.lua hosts/workstation/
   ```

3. Edit `hosts/workstation/system.nix` (copy from `hosts/x1/system.nix` as a starting point):
   - `hyprspace.hyprland.monitorsFile` should point at `./monitors.lua`
   - Update `networking.hostName`

4. Edit `hosts/workstation/monitors.lua` with your monitor setup.

5. Add the new host to the `monitorsFile` attrset in `modules/home/desktop.nix` (keyed by
   `hostName`) — it throws if a host isn't listed there.

6. Rebuild: `sudo nixos-rebuild switch --flake .#workstation`

7. Do the **per-host DMS theming setup** — Apply GTK Colors, the neovim template toggle, and
   the Firefox Material Fox extract. None of it comes from Nix. See
   [DMS application theming](#dms-application-theming).

## Known Issues

### TeamViewer (Wayland plugin + missing daemon)

Two separate things break TeamViewer on NixOS here, both in
`modules/home/packages.nix` / `modules/shared/desktop.nix`:

1. **The client crashes instantly on Wayland.** TeamViewer's .deb bundles only the `xcb` Qt
   platform plugin, but `modules/shared/desktop.nix` exports `QT_QPA_PLATFORM=wayland`
   session-wide. Qt therefore looks for a `wayland` plugin, finds none, and aborts in
   `QGuiApplication::init` — a `SIGABRT` core dump with **no visible error**, because the
   launcher spawns the GUI as a detached child (its stderr is thrown away). Diagnose with
   `QT_DEBUG_PLUGINS=1` on the GUI binary; the message is
   `Could not find the Qt platform plugin "wayland" in ""`. Fix: the `teamviewer-x11`
   wrapper in `modules/home/packages.nix` forces `QT_QPA_PLATFORM=xcb` (XWayland) for this
   app only. Two details matter: it must be a `symlinkJoin` (a bare `writeShellScriptBin`
   drops the package's `share/`, which is what puts TeamViewer in the launcher), and the
   `.desktop` file's `Exec=` points straight at `share/teamviewer/tv_bin/script/teamviewer`
   inside the store — bypassing `bin/teamviewer` entirely — so it has to be rewritten to the
   wrapper or clicking the launcher keeps crashing.
2. **`teamviewerd` has no NixOS module.** The GUI is only a frontend; the daemon owns
   `/run/teamviewerd.ipc`, holds the device ID and terminates connections. Without it the
   client reports "the daemon is not running" and `teamviewer --info` shows a blank ID.
   `teamviewer --daemon start` just shells out to `systemctl start teamviewerd.service`, so
   `modules/shared/desktop.nix` defines that unit. The daemon **exits 1 immediately** if a
   stale `ipc`/`pid` file is present (e.g. after a crash or a manual run), which looks like a
   `Restart=` loop — hence the `ExecStartPre` that clears both.

The client is per-user (`modules/home/packages.nix`), the daemon is system-wide and gated on
`hyprspace.desktop.enable`, so headless hosts never pull TeamViewer in. DMS caches the
application list: after this change, a launcher rescan (or re-login) may be needed before the
icon reappears.

### NVIDIA Legacy GPU Support (e.g., ThinkPad GeForce 920M)

The NVIDIA 5xx+ proprietary drivers dropped support for Maxwell (GM10x) GPUs. If a host has an
older NVIDIA dGPU (e.g., GeForce 920M), the default `nixpkgs` driver will fail to initialize —
causing kernel panics or post-boot lockups. Symptoms include `[drm] No compatible format found`
and `Cannot find any crtc or sizes` in dmesg.

**Fix options in `hosts/<name>/system.nix`:**

1. **Drop NVIDIA entirely** (recommended for weak dGPUs on Wayland):
   ```nix
   services.xserver.videoDrivers = ["modesetting"];
   # remove all hardware.nvidia.* blocks
   ```

2. **Pin legacy driver** (if you need NVIDIA):
   ```nix
   services.xserver.videoDrivers = ["nvidia"];
   hardware.nvidia.package = config.boot.kernelPackages.nvidiaPackages.legacy_470;
   ```

For per-host Hyprland GPU selection, add `env` to the host-specific Lua config
(e.g., `hosts/<name>/monitors.lua` or a host-local lua file required from `hyprland.lua`):
```lua
hl.env("WLR_DRM_DEVICES", "/dev/dri/card0")
```
Don't put GPU-specific `env` in the shared `configs/hyprland.lua`.

## Current Status

greetd+tuigreet is the display manager for all graphical hosts (x1, thinkpad, amd-workstation). The
`dankshell` branch implements the DankMaterialShell stack behind `hyprspace.shell` (see **Desktop
shell switch**); master stays on the waybar stack until merged.

### Next Steps
- Implement DankMaterialShell (see **Desktop shell switch**)
- Update flake to latest inputs

## Workflow Tips

- **Pre-commit hook**: Installed via `.githooks/pre-commit`. Run `git config core.hooksPath .githooks` on new clones to enable it. Auto-formats staged `.nix` files with alejandra before each commit.
- **Debugging**: Use `nix eval .#nixosConfigurations.$(hostname).config.hyprspace.hyprland.enable`
- **flake.lock**: Commit it for reproducible builds. Update with `nix flake update`
- **Secrets**: Edit `secrets/secrets.yaml` with `sops secrets/secrets.yaml` — never hand-edit the
  encrypted file directly.
- **Display manager**: greetd+tuigreet is configured in `modules/shared/desktop.nix`
  (`services.greetd`). To switch DMs, edit that file; auto-login and tuigreet flags live in the
  same block. The `greeter` user is created in the same module and is intentionally separate from
  `hyprspace.user`.
