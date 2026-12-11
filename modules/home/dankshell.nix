{
  config,
  osConfig ? {},
  pkgs,
  lib,
  self,
  ...
}: let
  # Driven by the NixOS-side switch (hyprspace.dankshell.enable). osConfig is
  # absent for standalone HM, where this cleanly defaults to disabled. The
  # dms flake module (imported in flake.nix for non-WSL hosts) provides the
  # programs.dank-material-shell options.
  enabled = osConfig.hyprspace.dankshell.enable or false;

  # opencode's TUI resolves light/dark from the terminal palette once at
  # startup. SIGUSR2 does run its theme-refresh handler, but on 2.2.5 the
  # re-detect never queries the terminal again (strace on a running TUI shows no
  # OSC 11 query after the signal), so poking a TUI does not change its mode.
  # What *does* re-theme it live is cli.json: opencode hot-reloads that file and
  # re-renders when theme.mode changes (re-verified on 2.2.5 with a pty capture:
  # a TUI started on mode=light repaints dark when the file is rewritten under
  # it). So mirror the DMS mode into cli.json whenever DMS rewrites the
  # Alacritty theme -- the file Alacritty hot-reloads. Light/dark is derived from
  # that theme's background luminance, the same signal opencode samples at
  # startup.
  #
  # Setting light/dark also sets the theme store's `lock`, so opencode stops
  # following the terminal on its own. That costs nothing here: Alacritty has no
  # mode 2031 anyway, and this hook re-asserts the mode on every switch.
  #
  # cli.json is app-owned and created lazily. OpenCode writes it only when a CLI
  # setting changes from the TUI, or as the target of the V1 tui.json/kv.json
  # migration -- its startup path returns without creating anything when there
  # is nothing to migrate (verified in the 2.2.5 bundle: `cli.config.migrate`
  # bails on `!Object.keys(w).length`). So on a host that never opened the
  # settings dialog the file simply does not exist, and the first version of
  # this hook, which exited early in that case, was a silent no-op from the day
  # it shipped (x1). Bootstrap it instead, but never while a V1 tui.json/kv.json
  # is still waiting: cli.json's existence is exactly what makes opencode skip
  # that migration.
  #
  # Once it exists, merge rather than replace and write through the existing
  # inode (truncate + rewrite) -- the live reload above was verified with an
  # in-place write, not a rename.
  # See docs/dev/opencode-live-theme-and-terminal-options.md.
  opencodeThemeSync = pkgs.writeShellScript "opencode-theme-sync" ''
    conf="''${XDG_CONFIG_HOME:-$HOME/.config}"
    state="''${XDG_STATE_HOME:-$HOME/.local/state}"
    theme="$conf/alacritty/dank-theme.toml"
    cli="$conf/opencode/cli.json"

    [ -r "$theme" ] || exit 0

    # First `background = '#rrggbb'` inside [colors.primary], the section DMS
    # writes and the value opencode samples at startup.
    hex=
    in_primary=0
    quote="'"
    dquote='"'
    while IFS= read -r line; do
      case "$line" in
        "[colors.primary]") in_primary=1 ;;
        "["*) in_primary=0 ;;
        background*)
          if [ "$in_primary" = 1 ] && [ "''${line#*#}" != "$line" ]; then
            hex="''${line#*#}"
            hex="''${hex%$quote}"
            hex="''${hex%$dquote}"
            break
          fi
          ;;
      esac
    done < "$theme"

    [[ $hex =~ ^[0-9a-fA-F]{6}$ ]] || exit 0

    r=$((16#''${hex:0:2}))
    g=$((16#''${hex:2:2}))
    b=$((16#''${hex:4:2}))
    # opentui's own background -> mode test: Rec. 601 luma
    # ((299r + 587g + 114b) / 1000 > 128). Kept exact, scaled by 1000.
    if [ $((299 * r + 587 * g + 114 * b)) -gt 128000 ]; then mode=light; else mode=dark; fi

    if [ ! -f "$cli" ]; then
      if [ -e "$conf/opencode/tui.json" ] || [ -e "$state/opencode/kv.json" ]; then
        exit 0
      fi
      ${pkgs.coreutils}/bin/mkdir -p "''${cli%/*}"
      tmp="$cli.$$.tmp"
      if printf '{\n  "$schema": "https://opencode.ai/v2/cli.json",\n  "theme": {\n    "mode": "%s"\n  }\n}\n' "$mode" > "$tmp" &&
        ${pkgs.coreutils}/bin/mv -f "$tmp" "$cli"; then
        exit 0
      fi
      ${pkgs.coreutils}/bin/rm -f "$tmp"
      exit 0
    fi

    current=$(${pkgs.jq}/bin/jq -r '.theme.mode // "system"' "$cli" 2>/dev/null) || exit 0
    [ "$current" = "$mode" ] && exit 0

    tmp=$(${pkgs.coreutils}/bin/mktemp)
    if ${pkgs.jq}/bin/jq --arg mode "$mode" '.theme = ((.theme // {}) + {mode: $mode})' "$cli" > "$tmp"; then
      ${pkgs.coreutils}/bin/cat "$tmp" > "$cli"
    fi
    ${pkgs.coreutils}/bin/rm -f "$tmp"
  '';

  # DMS 2.1.2's theme automation backend is constructed disabled, and
  # updateState() falls back to the zero value while Enabled is false -- so its
  # first state report is isLight=false (dark). ThemeAutoService applies that
  # snapshot during login, the backend is then enabled with the 18:00 -> 06:00
  # schedule and correctly recomputes light, but updateStateWithValues() only
  # notifies subscribers when the state changes and the shell has already
  # applied the stale one (x1, 2026-12-03: login at 12:53 painted light, went
  # dark one second later, and `theme.auto.getState` then said isLight=true
  # while `theme getMode` stayed dark; the backend never re-pushed, so it would
  # have stayed dark until 18:00).
  #
  # The session.json seed in manageDmsThemeSchedule cannot prevent this: the
  # override comes from the backend *after* the seed was applied, and DMS does
  # not re-read session.json. Re-assert the scheduled mode once DMS answers, and
  # keep re-asserting for a window after the shell first answers, because the
  # stale push lands roughly a second after the shell starts.
  dmsThemeReconcile = pkgs.writeShellScript "dms-theme-reconcile" ''
    dms=${lib.getExe config.programs.dank-material-shell.package}
    date=${pkgs.coreutils}/bin/date
    sleep=${pkgs.coreutils}/bin/sleep

    # Debounce double-starts. This unit is WantedBy both graphical-session.target
    # (ordinary login) and dms.service (so a manual `systemctl --user restart
    # dms` re-triggers it too), and a `nixos-rebuild`/`home-manager switch` that
    # changes dms.service hits both paths in the same activation: sd-switch
    # starts this unit directly because its target is already active, *and*
    # separately restarts dms.service, which re-fires it again via the Wants
    # link a few seconds later (observed on x1, 2026-12-03: two full runs,
    # 20:52:09-21 and 20:52:25-37, from one activation). Runs are sequential,
    # not concurrent, so systemd's own job de-duplication does not catch it --
    # a cooldown stamp does. $XDG_RUNTIME_DIR is tmpfs and cleared every boot,
    # which is the right lifetime here (this is a login/restart-scoped guard,
    # not persisted state).
    stamp="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/dms-theme-reconcile.stamp"
    now=$("$date" +%s)
    if [ -f "$stamp" ]; then
      last=$(cat "$stamp" 2>/dev/null || echo 0)
      if [ "$((now - last))" -lt 30 ]; then
        echo "dms-theme-reconcile: skipping, last ran $((now - last))s ago" >&2
        exit 0
      fi
    fi
    echo "$now" > "$stamp"

    stable=0
    up=0
    i=0
    # Poll for two minutes: DMS may not answer for a while on a slow login.
    while [ "$i" -lt 120 ]; do
      # Recompute every pass, not once, so a login that happens to cross
      # 18:00/06:00 follows the clock instead of fighting the transition.
      case "$("$date" +%H)" in
        0[6-9] | 1[0-7]) want=light ;;
        *) want=dark ;;
      esac

      cur=$("$dms" ipc call theme getMode 2>/dev/null)
      case "$cur" in
        light | dark)
          # Count only once the shell answers: that is when it has applied its
          # seeded mode and the backend's stale push is expected to land.
          up=$((up + 1))
          if [ "$cur" = "$want" ]; then
            stable=$((stable + 1))
            # Keep watching for 12s of shell uptime even while it agrees, so a
            # late stale push is corrected rather than accepted.
            if [ "$stable" -ge 4 ] && [ "$up" -ge 12 ]; then
              exit 0
            fi
          else
            # A request that fails here is retried on the next pass; DMS being
            # not-quite-ready is the only expected transient failure. Logged so
            # the journal shows whether the race actually fired on a given
            # login instead of having to infer it from run duration.
            echo "dms-theme-reconcile: correcting stale mode (dms said $cur, schedule wants $want)" >&2
            stable=0
            "$dms" ipc call theme "$want" >/dev/null
          fi
          ;;
      esac
      i=$((i + 1))
      "$sleep" 1
    done
    echo "dms-theme-reconcile: theme did not stay $want" >&2
    exit 1
  '';
in {
  config = lib.mkIf enabled {
    programs.dank-material-shell = {
      enable = true;
      systemd = {
        enable = true;
        restartIfChanged = true;
      };
      enableSystemMonitoring = true;
      enableVPN = true;
      enableDynamicTheming = true;
      enableAudioWavelength = true;
      enableCalendarEvents = false;
      # settings/session otherwise unmanaged — tweak in the DMS GUI. The
      # light/dark schedule is the exception and is pinned below.
    };

    # opencode live theming (see opencodeThemeSync). The path unit watches the
    # file DMS rewrites on every switch; matugen may replace it by rename, which
    # is why a systemd path unit is used instead of an inotify script (systemd
    # re-arms the watch after the replacement).
    systemd.user.paths.opencode-theme-sync = {
      Unit = {
        Description = "Watch the DMS-generated Alacritty theme";
      };
      Path = {
        PathChanged = "%h/.config/alacritty/dank-theme.toml";
        Unit = "opencode-theme-sync.service";
      };
      Install.WantedBy = ["default.target"];
    };

    systemd.user.services.opencode-theme-sync = {
      Unit = {
        Description = "Mirror the DMS light/dark mode into opencode";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${opencodeThemeSync}";
      };
      # Also run at login: self-heals cli.json if it was reset or if the theme
      # changed while the path unit was not running.
      Install.WantedBy = ["default.target"];
    };

    # Repair the DMS login-time theme race described on dmsThemeReconcile: the
    # backend applies its stale "disabled => dark" state after the seeded mode,
    # then never pushes the corrected light state.
    #
    # Wanted only by dms.service -- never directly by graphical-session.target.
    # A target waits for everything it wants, and this unit is After=dms.service,
    # which is itself After=graphical-session.target. Adding it to the target
    # closes a loop (target -> reconcile -> dms -> target); systemd breaks the
    # cycle by deleting dms.service/start, so DMS never launched at login (x1,
    # 2026-12-11). WantedBy=dms.service still gives both entry points: an
    # ordinary login starts the target, which starts dms, which pulls this in
    # after it; `systemctl --user restart dms` re-fires it via the same Wants
    # link, which is what repairs the race that restart reproduces.
    systemd.user.services.dms-theme-reconcile = {
      Unit = {
        Description = "Re-assert the scheduled DMS light/dark mode after startup";
        After = ["dms.service"];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${dmsThemeReconcile}";
      };
      Install.WantedBy = ["dms.service"];
    };

    # Theme + gamma schedule. DMS has two independent automations (theme mode
    # and gamma/night mode); both are pinned to Time with shared 18:00 -> 06:00
    # hours, so one clock drives the light/dark switch and the warm tint.
    #
    # Location mode is deliberately not used: geoclue2 has no IP source in the
    # NixOS module (the daemon logs "Unknown IP source method '(null)'"), and
    # DMS's ip-api.com fallback answers 403 to Go's default User-Agent. The
    # backend therefore fell back to (0, 0), where "sunset" is 11:36 CST -- the
    # theme flipped to dark at noon. Time mode removes that dependency.
    #
    # The keys are merged into the existing session.json rather than set via
    # programs.dank-material-shell.session, because that option makes the file
    # a read-only store symlink and freezes wallpaper/dock/history edits. DMS
    # keeps ownership; the schedule is simply re-asserted on each activation.
    # The hook also seeds the persisted light/dark mode to match the schedule
    # at activation time, so a boot during the day does not inherit the previous
    # night's mode. DMS 2.1.2's backend can still override that at login (it
    # starts disabled and reports dark); dms-theme-reconcile below repairs that.
    home.activation.manageDmsThemeSchedule = lib.hm.dag.entryAfter ["linkGeneration"] ''
      session="$HOME/.local/state/dms/session.json"

      # A fresh host has no session.json until DMS first saves one. Creating it
      # with the current configVersion keeps DMS from running migrations over
      # an empty file.
      if [ ! -f "$session" ]; then
        mkdir -p "$(dirname "$session")"
        printf '{"configVersion": 7}\n' > "$session"
      fi

      # Seed the persisted mode with what the schedule says *now*, so the first
      # paint after login matches the schedule instead of inheriting the mode
      # from the last shutdown. DMS 2.1.2 overrides this at startup with the
      # theme.auto backend's initial "disabled => dark" state; that race is
      # repaired by the dms-theme-reconcile unit, not here.
      case "$(date +%H)" in
        0[6-9] | 1[0-7]) theme_light=true ;;
        *) theme_light=false ;;
      esac

      tmp="$(mktemp "$session.XXXXXX")"
      if ! ${pkgs.jq}/bin/jq --argjson light "$theme_light" '
        .isLightMode = $light
        | .themeModeAutoEnabled = true
        | .themeModeAutoMode = "time"
        | .themeModeShareGammaSettings = true
        | .themeModeStartHour = 18
        | .themeModeStartMinute = 0
        | .themeModeEndHour = 6
        | .themeModeEndMinute = 0
        | .nightModeEnabled = true
        | .nightModeAutoEnabled = true
        | .nightModeAutoMode = "time"
        | .nightModeStartHour = 18
        | .nightModeStartMinute = 0
        | .nightModeEndHour = 6
        | .nightModeEndMinute = 0
        | .nightModeUseIPLocation = false
      ' "$session" > "$tmp"; then
        rm -f "$tmp"
        echo "manageDmsThemeSchedule: could not parse $session" >&2
        exit 1
      fi

      # Only replace the file when the merge actually changed something, so a
      # rebuild that does not touch the schedule leaves DMS's file (and its
      # inotify watch) alone. DMS does not notice an external atomic replace,
      # so a changed schedule needs `systemctl --user restart dms` (or a
      # re-login) before the new hours are evaluated.
      if [ "$(cat "$tmp")" = "$(cat "$session")" ]; then
        rm -f "$tmp"
      else
        mv "$tmp" "$session"
      fi
    '';

    # System monitoring widget backend (dux-gop, binary still named dgop), plus
    # adw-gtk3 for dynamic GTK3
    # theming. DMS's scripts/gtk.sh locates adw-gtk3{,-dark} through
    # XDG_DATA_DIRS, copies them into ~/.local/share/themes and patches them
    # with the generated palette so GTK3 apps (Evolution) follow light/dark.
    # Without it DMS falls back to a global @import of dank-colors.css into
    # gtk-3.0/gtk.css, which GTK caches -- colours land but need an app
    # restart, and the import is removed again by any later Apply GTK Colors.
    home.packages = [
      pkgs.adw-gtk3
      pkgs.dux-gop
    ];

    # Firefox profile root. Firefox resolves its default profile through the
    # legacy root ~/.mozilla/firefox whenever that path exists, and through the
    # XDG root ~/.config/mozilla/firefox otherwise (Firefox 158+ layout). The
    # single-instance D-Bus name is derived from the resolved profile path
    # (org.mozilla.firefox.<base64 of the path>), so a root that appears *while*
    # Firefox is running changes the name every later launch asks for: nobody
    # owns it, the profile lock is still held, and Firefox answers with
    # "already running, but is not responding" instead of opening a new window
    # (SUPER+SHIFT+RETURN appeared to stop working this way — the opentracker
    # shim in modules/home/usage-tracker.nix used to create that link on
    # demand, which is exactly that flip). Create the link here, before any
    # Firefox launch, so the resolved path never changes. A real legacy
    # profile tree is left untouched; an empty XDG root is created so the link
    # can never dangle (Firefox refuses to mkdir through it).
    home.activation.ensureFirefoxProfileRoot = lib.hm.dag.entryAfter ["linkGeneration"] ''
      if [ ! -e "$HOME/.mozilla/firefox" ] && [ ! -L "$HOME/.mozilla/firefox" ]; then
        mkdir -p "$HOME/.config/mozilla/firefox" "$HOME/.mozilla"
        ln -sfn "$HOME/.config/mozilla/firefox" "$HOME/.mozilla/firefox"
      fi
    '';

    # Firefox / Material Fox. DMS regenerates
    # ~/.config/DankMaterialShell/firefox.css on every theme switch; that file
    # carries a light block plus a @media (prefers-color-scheme: dark) block,
    # so Material Fox selects the matching palette off the desktop colour
    # scheme without needing a restart.
    #
    # configs/firefox/user.js is installed into whichever profile profiles.ini
    # marks Default, because Firefox names profile directories with a random
    # suffix that Nix cannot predict. It pins only the three prefs Material Fox
    # needs. Theme selection is deliberately not pinned: the add-on DB and its
    # addonStartup.json.lz4 cache own it, and Firefox Sync is stopped from
    # overriding it by the locked
    # services.sync.prefs.sync.extensions.activeThemeID pref in
    # modules/home/packages.nix. Select "System theme -- auto" in
    # about:addons -> Themes; see docs/dev/dms-theme-sync.md.
    #
    # The hook also keeps the theme-material-blue.css symlink in place: DMS's
    # firefox.css is a drop-in for that Material Fox file, and the link is the
    # piece most likely to be lost (fresh profile, manual extract redone).
    home.activation.installFirefoxMaterialFox = lib.hm.dag.entryAfter ["linkGeneration"] ''
      # Deliberately bash builtins only. The NixOS activation environment has a
      # minimal PATH with no awk/grep/sed, so an external parser here fails the
      # whole activation with 127 and takes home-manager-cody.service down with
      # it. coreutils (install) is always present.
      ffroot="$HOME/.config/mozilla/firefox"
      if [ -f "$ffroot/profiles.ini" ]; then
        profile_rel=""
        path=""
        while IFS= read -r line; do
          case "$line" in
            "[Profile"*) path="" ;;
            Path=*) path="''${line#Path=}" ;;
            Default=1) if [ -n "$path" ]; then profile_rel="$path"; break; fi ;;
          esac
        done < "$ffroot/profiles.ini"
        if [ -n "$profile_rel" ] && [ -d "$ffroot/$profile_rel" ]; then
          # Preserve extensions.webextensions.uuids. That pref maps each
          # extension ID to the UUID naming its storage directory, and it is
          # the only pointer to that data. It is per-machine, so it cannot be
          # shipped in configs/firefox/user.js, but it must survive a rebuild:
          # if it is lost Firefox assigns fresh uuids, orphans every storage
          # directory, and all extensions silently lose their settings, tokens
          # and logins while still reporting as enabled.
          uuids=""
          for f in user.js prefs.js; do
            if [ -f "$ffroot/$profile_rel/$f" ]; then
              while IFS= read -r line; do
                case "$line" in
                  user_pref\(\"extensions.webextensions.uuids\"*) uuids="$line" ;;
                esac
              done < "$ffroot/$profile_rel/$f"
              [ -n "$uuids" ] && break
            fi
          done

          install -Dm644 "${self + /configs/firefox/user.js}" "$ffroot/$profile_rel/user.js"
          if [ -n "$uuids" ]; then
            printf '\n%s\n' "$uuids" >> "$ffroot/$profile_rel/user.js"
          fi
          # Repoint the Material Fox palette at DMS's firefox.css. ln is
          # coreutils, so it is on the activation PATH.
          if [ -d "$ffroot/$profile_rel/chrome" ] && [ -e "$HOME/.config/DankMaterialShell/firefox.css" ]; then
            ln -sfn "$HOME/.config/DankMaterialShell/firefox.css" "$ffroot/$profile_rel/chrome/theme-material-blue.css"
          fi
        fi
      fi
    '';
  };
}
