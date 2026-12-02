# opencode live theme + terminal choice (Alacritty vs Ghostty)

Research note for two linked questions asked on 2026-11-30:

1. Why the opencode TUI only picks up the DMS light/dark switch after a restart, and what can be
   done about it while the TUI stays open.
2. Alacritty vs Ghostty — full comparison, and whether Ghostty's tabs/splits can be removed
   entirely so it behaves like a single-surface terminal.

Status: **Option C in Part 2 is implemented** (2026-12-01). Option B (SIGUSR2 poke) shipped first
but does not work on opencode 2.2.5: the signal reaches the TUI's theme-refresh handler, yet the
re-detect never queries the terminal again, so a running TUI keeps its startup mode. The shipped
implementation is `opencode-theme-sync.path` / `opencode-theme-sync.service` in
`modules/home/dankshell.nix`, which watch `~/.config/alacritty/dank-theme.toml` and mirror the
DMS light/dark mode into `~/.config/opencode/cli.json` (`theme.mode`), which opencode does
hot-reload. Everything below is kept as the evidence and the option set; the corrections in place
supersede the original wording.

**Follow-up (2026-12-01, evening, `x1`):** the first cut of the hook was a silent no-op on any
host that had never opened the TUI settings dialog, because `cli.json` is created lazily and the
hook exited when the file was absent. It now bootstraps the file (see Part 2, Option C). The live
reload itself was re-verified on `x1` with an isolated pty capture (recipe in Part 7).

Versions checked on `x1` on 2026-11-30; the corrections below and the implementation were verified
on `amd-workstation` the same day (same opencode 2.2.5 build). The Option B failure and the
Option C replacement were verified on `amd-workstation` on 2026-12-01.

| Thing | Version |
| --- | --- |
| opencode | 2.2.5 (`pkgs.opencode` + node_modules hash override in `modules/home/opencode.nix`) |
| Alacritty | 0.17.0 |
| Ghostty | 1.4.0, installed by `modules/shared/packages.nix` (no `programs.ghostty` config; keybinds still launch Alacritty) |
| DMS | 2.1.2 (`dms-shell-2.1.2+date=2026-11-08_43255a4`) |
| home-manager | pinned input, has `programs.opencode` and `programs.ghostty` modules |

---

# Part 1 — Why opencode does not follow the switch

## The chain

1. DMS switches the desktop between light and dark on the 18:00/06:00 schedule (see
   `docs/dev/dms-theme-sync.md`) and rewrites its per-app theme files, including
   `~/.config/alacritty/dank-theme.toml`.
2. Alacritty live-reloads that import and repaints. (Imported config files became live-reloadable
   in Alacritty 0.14.0 — changelog: "Config import changes not being live reloaded". The comment
   in `modules/home/desktop.nix` about hot-reloading imports is therefore correct on 0.17.)
3. opencode does **not** poll the terminal. Its TUI (opentui) enables DEC private mode 2031
   (`CSI ? 2031 h`), listens for `CSI ? 997;1n` (dark) / `CSI ? 997;2n` (light), and otherwise
   samples the palette once at startup (OSC 10/11, light/dark derived from background luminance).
4. Alacritty does not implement mode 2031, so the notification never arrives. The TUI keeps the
   mode it resolved at startup until relaunched.

## Evidence

Strings/handlers in the bundled CLI (`/nix/store/...-opencode-2.2.5/bin/.opencode-wrapped`):

- `handleSequence(e){if(e==="\x1B[?997;1n"||e==="\x1B[?997;2n")return this.requestThemeOscColors()...}`
  — mode is re-derived from the OSC 11 background reply (`applyThemeMode(...)`).
- `r.prependInputHandler(R)` with the same two sequences as a raw-input fallback.
- `signals:{sigint:w("SIGINT"),sigusr2:w("SIGUSR2")}` and
  `subscribeThemeSignal:t.host.signals.sigusr2.subscribe` — SIGUSR2 is wired to a theme refresh.
- `handleThemeSignal` → `clearPaletteCache()` + `getPalette({size:256})` → re-read palette and mode.
- `theme.mode` schema: `system | dark | light`; `system` "follows the terminal". Setting
  `dark`/`light` in `cli.json` also sets an internal `lock`, so it stops following the terminal.
- CLI settings are hot-reloaded while the TUI runs ("Valid edits reload while the TUI is running").

Mode 2031 support (terminfo.dev, matrix dated 2026-09-28):

| Terminal | 2031 |
| --- | --- |
| Ghostty 1.3.1 | yes |
| Kitty 0.46.2 | yes |
| iTerm2 3.6.9 | yes |
| foot, tmux 3.6 | yes |
| **Alacritty 0.26.0-dev** | **no** ("Mode 2031 not implemented in alacritty") |
| xterm.js, VS Code, Warp, Cursor | no |

Overall feature matrix on terminfo.dev: Alacritty ~76% (176/233, rank #10 of 12), with gaps in
Core/Modern/Rich TUI, Legacy and Unicode baselines.

## What is *not* the problem

- Not DMS: it writes the Alacritty theme file on every switch (`~/.config/alacritty/dank-theme.toml`,
  currently light).
- Not the hot-reload path: `cli.json` edits do re-theme a running TUI (re-verified 2026-12-01 on
  `x1` with a pty capture; recipe in Part 7).
- **But** `~/.config/opencode/cli.json` is app-owned *and* created lazily: opencode writes it only
  when a CLI setting changes from the TUI, or as the target of the V1 `tui.json`/`kv.json`
  migration. Its startup path creates nothing when there is nothing to migrate
  (`cli.config.migrate` returns early on `!Object.keys(w).length` in the 2.2.5 bundle), so on a host
  that never opened **Open settings** the file does not exist at all — which is the state `x1` was
  in. The first shipped hook exited early on a missing file, so it was a no-op on exactly the hosts
  that needed bootstrapping. `amd-workstation` worked only because the file already existed there.

---

# Part 2 — Options for a live switch

## Option A — keybind (manual, instant)

`theme.switch`, `theme.switch_mode` and `theme.mode.lock` exist as commands but default to `none`.

```jsonc
// ~/.config/opencode/cli.json
{ "keybinds": { "theme.switch_mode": "<leader>L" } }
```

`/themes` and `Ctrl+P` → Open settings → Theme do the same. Zero machinery, one keypress per
switch. Does not automate anything.

## Option B — poke the TUI with SIGUSR2 (tried, does not work)

SIGUSR2 is wired to the TUI's theme-refresh handler, so this looked like "re-run startup theming
without restarting". It does not re-theme on 2.2.5: the handler runs
(`clearPaletteCache()` + `getPalette()`), but the renderer never issues a new OSC 10/11 query, so
the palette comes back unchanged and `handlePalette` re-renders with the old mode. Evidence from a
running TUI on `amd-workstation` (2026-12-01): after `kill -USR2 <pid>` the process survives and
`strace -f -p <pid> -e trace=read,write,ioctl` shows no `]11;?` query and no repaint; the window
stays dark. A restart is still the only thing that re-detects at startup.

The matcher detail is kept because it is still useful for diagnostics: on 2.2.5 the TUI processes
**rename their cmdline to exactly `opencode`**, so the obvious pattern matches nothing:

```bash
# draft pattern from the first pass -- matches no TUI process on 2.2.5:
pgrep -af '\.opencode-wrapped opencode$'   # -> nothing

# what actually selects the TUI (and only the TUI):
pgrep -af -x opencode                      # -> "opencode" per terminal
```

The shared backend keeps `/nix/store/.../.opencode-wrapped serve --service`, so `-f -x opencode`
excludes it. Do **not** use an unanchored `pkill -USR2 opencode` (or any pattern that can reach the
service): SIGUSR2's default disposition is *terminate*.

Automation sources considered (these still apply to Option C, which reuses the first one):

- systemd user `PathChanged=` unit on `%h/.config/alacritty/dank-theme.toml` — **chosen**; direct,
  and terminal-agnostic in the sense that it tracks whatever writes the theme.
- `gsettings monitor org.gnome.desktop.interface color-scheme` — DMS rewrites this key on every
  switch (per `AGENTS.md`), but it races the theme file write and needs a shell loop to stay alive.

## Option C — rewrite `theme.mode` in `cli.json` (implemented)

`cli.json` edits reload live, and `theme.mode = light|dark` re-themes the running TUI. Verified on
2.2.5 on `amd-workstation`: writing `"theme": {"mode": "light"}` into `cli.json` flipped two
already-running dark TUIs to light immediately, no signal or restart. The shipped hook therefore
derives the mode from the Alacritty theme instead of poking processes:

- `opencode-theme-sync.path` — `PathChanged=%h/.config/alacritty/dank-theme.toml`, `WantedBy=
  default.target`.
- `opencode-theme-sync.service` — `Type=oneshot`, also `WantedBy=default.target` so it re-asserts
  the mode at login. It parses the first `background = '#rrggbb'` under `[colors.primary]` of
  `dank-theme.toml`, computes Rec. 601 luma (`299r+587g+114b > 128000` = light, the exact test
  opentui uses at startup), and, only when `cli.json`'s `.theme.mode` differs, merges
  `.theme = ((.theme // {}) + {mode: $mode})` with jq. The write goes through the existing inode
  (`cat tmp > cli.json`) because the live-reload above was verified with an in-place write, not a
  rename. When `cli.json` does not exist yet the hook **creates** it, unless a V1
  `tui.json`/`kv.json` still needs migrating (creating it would suppress the migration).

Trade-offs:

- Setting `light`/`dark` **locks** the mode (`lock = mode` in the theme store), so it no longer
  follows the terminal. On Alacritty that costs nothing today, and the hook re-asserts the mode on
  every switch; it becomes wrong the moment the terminal can tell opencode itself (Option D).
- Ownership: `~/.config/opencode/cli.json` is already app-owned on this host (Home Manager does not
  manage it; `programs.opencode.cli` is unset), so no `mutableSettings` change is needed. But
  OpenCode 2 rewrites the whole file when settings change from the TUI, so the hook merges rather
  than replaces and can still lose a concurrent write (the switch happens at 06:00/18:00, so the
  race is narrow). Doing it through Home Manager instead requires
  `programs.opencode.mutableSettings = true`, which moves `opencode.json` behind `OPENCODE_CONFIG`
  — an env var this repo does not deliver to Hyprland-launched terminals, so the Hermes provider
  would disappear. Do not take that route for theming.

## Option D — change terminal

Any terminal with mode 2031 (Ghostty, Kitty, foot, WezTerm, xterm, iTerm2) makes
`"theme": { "mode": "system" }` live with no hook at all. See Part 3.

## Recommendation

Option C is implemented for Alacritty. Option D remains an option if a terminal switch is wanted
anyway. Option B is dead on 2.2.5 — do not re-introduce it without first confirming that a
SIGUSR2 produces an OSC 11 query.

---

# Part 3 — Alacritty vs Ghostty

## One-line difference

Alacritty is a terminal **canvas** (Rust, Apache-2.0, 2017): GPU rendering, text, scrollback, vi
mode, hints, and nothing else. Ghostty is a terminal **application** (Zig, MIT, 1.0 Dec 2024): the
same GPU rendering plus native UI, tabs/splits, font shaping, image protocols and the modern VT
feature set.

## Comparison

| | Alacritty 0.17 | Ghostty 1.4 |
| --- | --- | --- |
| Language / GPU | Rust, OpenGL | Zig, OpenGL on Linux / Metal on macOS |
| Design | minimal, no UI chrome | full app, native GTK4 shell on Linux |
| Tabs / splits / windows | none — WM or tmux | built in |
| Ligatures, font features | no | yes |
| Grapheme clustering (flags, ZWJ, skin tones, VS16) | weak (flags/VS16 unhandled per terminfo.dev) | correct |
| Images | none (no sixel, no kitty graphics, no OSC 1337) | Kitty graphics protocol |
| Mode 2031 (live light/dark) | no | yes |
| Light/dark theming | colours only; "live" via rewritten config import | `theme = dark:X,light:Y`, follows system appearance, notifies apps |
| Config | TOML + `import`, live reload incl. imports (0.14+) | `key = value`, `config-file` includes, reload on `ctrl+shift+,` or SIGUSR2 (1.2+) |
| Runtime control | `alacritty msg create-window` / `msg config` / `msg get-config` | `ghostty +show-config`, `+validate-config`, `+list-themes`, `+list-keybinds`, SIGUSR2 reload |
| Shell integration | none | bash/zsh/fish/elvish, ssh terminfo |
| VT completeness | ~76% terminfo.dev, rank #10/12 | near top of the matrix |
| Maturity | 8+ years, slow and stable | young, fast-moving |
| Footprint | tiny, few deps, instant start | heavier (GTK4 app, more memory, slower cold start) |
| Nix | plain package | `pkgs.ghostty` 1.4.0 + full `programs.ghostty` HM module |

Shared: GPU rendering, truecolor, reflow, Kitty keyboard protocol, OSC 52, OSC 8 hyperlinks,
native Wayland, sane scrollback/selection.

## Where Alacritty wins

- Predictability: a surface that renders bytes; no tabs, menu, or CSD titlebar fighting Hyprland.
- Weight: smallest memory, fastest startup, no GTK runtime in the path.
- Config model: TOML + `import` with live reload of imported files, plus `alacritty msg config`
  runtime overrides.
- Age: almost no regression churn; dotfiles stay valid for years.

Costs: no ligatures, no images, weak emoji, no scheme-change protocol.

## Where Ghostty wins

- Font shaping: ligatures, font features, correct grapheme clustering.
- Images via the Kitty graphics protocol.
- Live light/dark done properly (follows appearance **and** notifies apps via 2031).
- Built-ins: tabs, splits, shell integration, hundreds of themes, CLI introspection.
- Good Nix story: package + HM module already available in the pinned inputs.

Costs: younger/faster churn; GTK4 dependency and heavier process; tabs/splits duplicate Hyprland
and create keybind conflicts; CSD look needs `window-decoration = none` to blend in;
`gtk-single-instance` shares one process across windows.

---

# Part 4 — Making Ghostty single-surface

Ghostty has no build-level "tabs disabled" switch. The practical equivalent is three levers:
hide the bar, remove the chrome that offers the actions, and unbind the actions themselves.

## Config

```ini
# ~/.config/ghostty/config
window-show-tab-bar = never     # 1.2.0+; always|auto|never (gtk-tabs-location=hidden is an alias)
window-decoration = none        # no CSD header bar → no "+"/menu; Hyprland draws the border
confirm-close-surface = false   # no "process still running" prompt
# quit-after-last-window-closed already defaults to true on Linux
```

`window-decoration` accepts `auto|server|client|none` (1.1+; `false` maps to `none`). On Hyprland
`auto` resolves to CSD, so `none` is what gives the Alacritty-like borderless window.

## Linux default keybinds that create/navigate tabs and splits

From `src/config/Config.zig` (`Set.defaults`, non-Darwin branch):

| Default | Action |
| --- | --- |
| `ctrl+shift+t` | `new_tab` |
| `ctrl+shift+w` | `close_tab` (it overwrites the earlier `close_surface` binding) |
| `ctrl+tab` / `ctrl+shift+tab` | `next_tab` / `previous_tab` |
| `ctrl+shift+left/right` | `previous_tab` / `next_tab` |
| `ctrl+page_up` / `ctrl+page_down` | `previous_tab` / `next_tab` |
| `ctrl+shift+o` | `new_split:right` |
| `ctrl+shift+e` | `new_split:down` |
| `ctrl+alt+arrows` | `goto_split` in that direction |
| `ctrl+super+[` / `ctrl+super+]` | `goto_split:previous` / `next` |
| `ctrl+shift+super+arrows` | `resize_split` |

Also relevant: `ctrl+shift+n` = `new_window`, `ctrl+shift+q` = `quit`, `alt+f4` = `close_window`,
`ctrl+shift+,` = `reload_config`, `ctrl+shift+p` = `toggle_command_palette`.

## Two ways to kill the bindings

Surgical — keep all other defaults, unbind by trigger:

```ini
keybind = ctrl+shift+t=unbind
keybind = ctrl+shift+o=unbind
keybind = ctrl+shift+e=unbind
keybind = ctrl+tab=unbind
keybind = ctrl+shift+tab=unbind
keybind = ctrl+shift+left=unbind
keybind = ctrl+shift+right=unbind
keybind = ctrl+page_up=unbind
keybind = ctrl+page_down=unbind
keybind = ctrl+alt+up=unbind
keybind = ctrl+alt+down=unbind
keybind = ctrl+alt+left=unbind
keybind = ctrl+alt+right=unbind
keybind = ctrl+super+bracketleft=unbind
keybind = ctrl+super+bracketright=unbind
```

Discover the full set instead of trusting the table:

```bash
ghostty +list-keybinds --default | grep -Ei 'tab|split'
```

Nuclear — `keybind = clear` (what the HM module's `clearDefaultKeybinds` emits), then re-add only
what is used:

```ini
keybind = clear
keybind = ctrl+shift+c=copy_to_clipboard
keybind = ctrl+shift+v=paste_from_clipboard
keybind = ctrl+equal=increase_font_size:1
keybind = ctrl+minus=decrease_font_size:1
keybind = ctrl+shift+comma=reload_config
```

## Remaining holes

- The **command palette** (`ctrl+shift+p`) lists New Tab/New Split and can create them. Unbind it
  (`toggle_command_palette`) if the palette is not wanted, or accept the escape hatch.
- `gtk-single-instance` (default `detect`) makes a second launch a new **window** in the shared
  process — the Alacritty-like behaviour — so leave it.
- Without `ctrl+shift+,`, reload config with `kill -USR2 $(pgrep -x ghostty)` or
  `systemctl --user reload app-com.mitchellh.ghostty.service` (Ghostty 1.2+).

## HM sketch

```nix
programs.ghostty = {
  enable = true;
  settings = {
    window-show-tab-bar = "never";
    window-decoration = "none";
    confirm-close-surface = false;
    keybind = [
      "clear"
      "ctrl+shift+c=copy_to_clipboard"
      "ctrl+shift+v=paste_from_clipboard"
      "ctrl+equal=increase_font_size:1"
      "ctrl+minus=decrease_font_size:1"
    ];
  };
};
```

---

# Part 5 — What a switch would touch in this repo

Current Alacritty wiring (all verified present):

- `modules/home/desktop.nix` — `programs.alacritty` and the hand-written
  `.config/alacritty/alacritty.toml` whose `[general] import` points at DMS's theme file.
- `configs/keybinds.lua` — `local terminal = "alacritty"` for every spawn/launcher binding.
- `configs/taskwarrior/adaptive.theme` — comment assumes DMS rewrites the Alacritty theme.
- DMS writes `~/.config/alacritty/dank-theme.toml`, and also Kitty files
  (`~/.config/kitty/dank-theme.conf`, `dank-tabs.conf`) that nothing uses.

DMS 2.1.2 theming support:

| Template toggle | Output |
| --- | --- |
| `matugenTemplateAlacritty` | `~/.config/alacritty/dank-theme.toml` (active) |
| `matugenTemplateKitty` | `~/.config/kitty/*` (generated, unused) |
| `matugenTemplateGhostty` | `~/.config/ghostty/themes/dankcolors` (default `true`; already generated, Ghostty unused) |
| `matugenTemplateNeovim` | enabled (`~/.config/nvim` colours) |

`~/.config/ghostty/themes/dankcolors` is already being written even though Ghostty has no
`programs.ghostty` config and no keybind launches it. So Ghostty palette sync needs only
`theme = dankcolors` plus a reload: the theme file is regenerated per switch, and Ghostty does not
watch its config, so it would need its own `PathChanged=` + SIGUSR2 unit (sibling to the opencode
one, not a replacement — see Part 6 note on mode 2031).

A switch would also need: `programs.alacritty` → `programs.ghostty` in `modules/home/desktop.nix`,
the `local terminal` in `configs/keybinds.lua`, the XDG default terminal / `.desktop` entry, and
the `adaptive.theme` comment.

---

# Part 6 — Recommendation

- If Alacritty is otherwise fine: **stay**, and add the `theme.mode` hook (Option C) plus optionally
  the `theme.switch_mode` keybind. Two lines versus a stack migration. *(Done: the sync unit ships in
  `modules/home/dankshell.nix`; the keybind is unset, so `/themes` or the TUI settings remain the
  manual path.)*
- Switch to Ghostty only if ligatures/images/emoji are wanted, or to fix light/dark at the terminal
  layer instead of carrying a hook. Ghostty's handling is the correct one; Alacritty's is a
  workaround. Note the opencode hook would then be unnecessary (mode 2031 replaces it), but Ghostty
  still needs the reload mechanism described in Part 5.

Open questions if the switch is pursued:

1. ~~Does DMS's Ghostty template actually get enabled/generated?~~ Answered: yes — `dankcolors`
   is already written on this host.
2. What reloads Ghostty after the theme file changes — a `PathChanged=` unit on
   `~/.config/ghostty/themes/dankcolors`, or its own SIGUSR2 poke alongside the opencode one?
3. Does the `window-decoration = none` + `window-show-tab-bar = never` combination still expose a
   GTK menu on 1.4 (the 1.2 code hides the header bar when CSDs are off, but this was not tested)?

---

# Part 7 — Reproduction commands

```bash
# opencode version and signal handler evidence
opencode --version
strings -a "$(readlink -f "$(command -v opencode)" | sed 's#/bin/opencode$#/bin/.opencode-wrapped#')" \
  | grep -o -E '.{40}997;.{40}'
strings -a "$(readlink -f "$(command -v opencode)" | sed 's#/bin/opencode$#/bin/.opencode-wrapped#')" \
  | grep -c sigusr2

# theme refresh by signal (TUI only — never the serve process). On 2.2.5 the TUI
# cmdline is exactly "opencode"; the draft wrapped-path pattern matches nothing.
# Kept for diagnostics only: the signal does not re-detect on 2.2.5 (Option B).
pgrep -af -x opencode
pkill -USR2 -f -x opencode

# the shipped unit (dankshell stack only)
systemctl --user list-units 'opencode-theme-sync*'
systemctl --user start opencode-theme-sync.service
journalctl --user -u opencode-theme-sync -n 20 --no-pager
touch ~/.config/alacritty/dank-theme.toml   # PathChanged -> service
jq .theme.mode ~/.config/opencode/cli.json  # what the hook asserts

# Re-verify that a cli.json edit re-themes a RUNNING TUI, without touching the
# working session: isolated XDG dirs, pty capture via script(1). Start on light,
# rewrite to dark 8s in; the capture must contain light frames FIRST and dark
# frames LAST. A single-mode capture means no reload happened (or the TUI read
# the config after the rewrite -- rerun).
T=/tmp/oct
rm -rf $T; mkdir -p $T/config/opencode $T/data $T/state $T/cache
printf '{"$schema":"https://opencode.ai/v2/cli.json","theme":{"mode":"light"}}' > $T/config/opencode/cli.json
( sleep 8; printf '{"$schema":"https://opencode.ai/v2/cli.json","theme":{"mode":"dark"}}' > $T/config/opencode/cli.json ) &
env -u OPENCODE -u OPENCODE_TERMINAL \
  XDG_CONFIG_HOME=$T/config XDG_DATA_HOME=$T/data XDG_STATE_HOME=$T/state XDG_CACHE_HOME=$T/cache \
  TERM=xterm-256color COLORTERM=truecolor \
  timeout 16 script -qfec "opencode --standalone" $T/typescript < /dev/null > /dev/null
wait
# built-in theme backgrounds: light = 48;2;255;255;255, dark = 48;2;10;10;10
grep -o '48;2;255;255;255m\|48;2;10;10;10m' $T/typescript | uniq -c

# Alacritty theme file DMS rewrites, and import live-reload proof
ls -l ~/.config/alacritty/dank-theme.toml
alacritty --version

# Ghostty option/keybind introspection (needs the package)
ghostty +list-keybinds --default | grep -Ei 'tab|split'
ghostty +show-config --default --docs | grep -A8 'window-show-tab-bar'

# DMS template inventory
dms ipc call settings dump | grep -o '"matugenTemplate[^"]*": *[a-z]*'
```

## References

- <https://terminfo.dev/modes/mode-2031-color-scheme>
- <https://terminfo.dev/terminals/alacritty>
- <https://ghostty.org/docs/config/reference> (`window-show-tab-bar`, `window-decoration`,
  `confirm-close-surface`, `quit-after-last-window-closed`)
- <https://ghostty.org/docs/config/keybind> (`unbind`, `clear`)
- <https://ghostty.org/docs/features/theme> (`theme = dark:X,light:Y`)
- <https://ghostty.org/docs/linux/systemd> (reload via SIGUSR2)
- <https://alacritty.org/changelog.html> (0.14.0: import live reload)
- opencode 2.2.5 bundle strings, and the V2 CLI settings docs for `theme.mode` / `theme.switch_mode`
