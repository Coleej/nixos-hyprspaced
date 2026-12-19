{
  config,
  lib,
  pkgs,
  ...
}: let
  serverUrl = "http://pve.allosaurus-cod.ts.net:4096";

  # Client wrapper for the headless OpenCode v2 server on pve. Plain `opencode`
  # is untouched and keeps using the local service/config/DB; only
  # `opencode-remote` points at pve.
  #
  # OpenCode v2 has no server-URL env var or config key and only accepts the
  # password through OPENCODE_PASSWORD. Read the sops-decrypted password at
  # launch so it never enters the Nix store.
  opencodeRemote = pkgs.writeShellApplication {
    name = "opencode-remote";
    runtimeInputs = [pkgs.opencode];
    text = ''
      OPENCODE_PASSWORD="$(<${config.sops.secrets."opencode/client-password".path})"
      export OPENCODE_PASSWORD
      server_url=${lib.escapeShellArg serverUrl}

      # The CLI sends its local cwd as the session location, resolved on the
      # server. Default to the server's workspace root unless already in the
      # matching local mirror.
      case "$PWD" in
        /workspace|/workspace/*) ;;
        *) cd /workspace || exit 1 ;;
      esac

      # Server URL must be on the command line. Root TUI takes --server before
      # its directory argument; server-backed subcommands take it after the
      # subcommand.
      case "''${1-}" in
        run|mini|api|models|reload|stats|theme|session)
          sub="$1"
          shift
          exec opencode "$sub" --server "$server_url" "$@"
          ;;
        *)
          exec opencode --server "$server_url" "$@"
          ;;
      esac
    '';
  };
in {
  # opencode AI coding agent — shared by all hosts (desktop + WSL).
  # programs.opencode.enable installs the package via home.packages, so the
  # package is intentionally NOT listed in modules/shared/packages.nix or
  # modules/home/packages-wsl.nix. pkgs.opencode is listed explicitly below
  # alongside the pve client wrapper.
  #
  # settings  → ~/.config/opencode/opencode.json  ($schema auto-added)
  # cli       → ~/.config/opencode/cli.json       (v2 terminal settings: theme,
  #                                               keybinds, UI state. App-owned:
  #                                               opencode rewrites it, so it is
  #                                               deliberately not managed here.)
  # Secrets: use opencode's "{file:<sops path>}" substitution in settings values
  # so keys stay out of the Nix store.
  home.packages = [
    pkgs.opencode
    opencodeRemote
  ];

  programs.opencode = {
    enable = true;
    settings = {
      provider = {
        hermes = {
          # Responses API (@ai-sdk/openai) instead of @ai-sdk/openai-compatible:
          # /v1/chat/completions streams a custom `hermes.tool.progress` SSE
          # event that opencode's chunk validator rejects the moment Hermes
          # calls a tool (upstream opencode#36428). /v1/responses avoids that.
          #
          # Known limitation: Hermes runs its tools server-side and still
          # surfaces them as function_call items in the /v1/responses stream,
          # so opencode logs "unavailable tool 'terminal'" and a "No user
          # message found in input" follow-up. The final answer still arrives.
          # A clean fix needs a server-side text-only patch (deferred).
          npm = "@ai-sdk/openai";
          name = "Hermes Agent";
          options = {
            baseURL = "http://100.70.193.47:8642/v1";
            # Key stays out of the Nix store: opencode reads the sops-decrypted
            # file at runtime. Declared in secrets.nix (desktop) / secrets-wsl.nix.
            apiKey = "{file:${config.sops.secrets.hermes_api_server_key.path}}";
          };
          models = {
            hermes-agent = {
              name = "Hermes Agent";
            };
          };
        };
      };
    };
  };
}
