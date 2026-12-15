# Hermes Desktop on NixOS

Plan for installing Hermes Desktop from upstream's flake on `amd-workstation` and
`x1`, and pointing it at the Hermes VM (`hermes`, Tailscale `100.70.193.47`).

## Desktop repo (`nixos-config`)

1. Add the Hermes flake input in `flake.nix`:

   ```nix
   hermes-agent.url = "github:NousResearch/hermes-agent";
   ```

   Do not override its `nixpkgs`; the VM repo deliberately lets Hermes build
   against its own locked inputs. Pin it in `flake.lock`.

2. Install only on `amd-workstation` and `x1`:

   - Add a `hermesDesktop = true` flag to those two entries in `flake.nix`;
     leave `thinkpad` and `wsl` untouched.
   - In `makeHostConfig`, conditionally import
     `hermes-agent.homeManagerModules.default` and
     `./modules/home/hermes.nix`.

3. Create `modules/home/hermes.nix`:

   ```nix
   {config, ...}: {
     services.hermes-agent.hermesHome = "${config.home.homeDirectory}/.config/hermes";
     programs.hermes-agent.desktop.enable = true;
   }
   ```

   - Desktop app only; `services.hermes-agent.enable` stays `false`, so there is
     no local gateway/backend service.
   - State lives in `~/.config/hermes` instead of `~/.hermes`.
   - Any existing `~/.hermes` on either host must be moved manually.

4. Validate builds on each host (`--flake .#$(hostname)`). The first build is
   slow: it compiles Hermes Desktop and its large default closure.

## Hermes VM (`/home/cody/nixos-hermes` on `hermes`)

1. Upgrade Hermes by updating the `hermes-agent` flake input and committing
   `flake.lock`. Check upstream module/config changes before switching.

2. Migrate the VM backend config in `modules/hermes-agent.nix`:

   - The VM repo's newer upstream commits already moved Desktop/Webapp onto
     the gateway listener (`backend.mode = "none"` + `settings.webapp`) and
     kept port `9119` so existing Desktop connections/bookmarks still work:

     ```nix
     settings.webapp = {
       enabled = true;
       host = "100.70.193.47";
       port = 9119;
       public_url = "http://hermes.allosaurus-cod.ts.net:9119";
     };
     ```

     Tailscale-only exposure remains enforced by the VM firewall and the
     Webapp auth gate.

   - Keep the existing basic-auth env vars from the `hermes/env` sops secret.
   - Leave the `:8642` API server setup untouched for opencode.

3. Deploy and verify on the VM:

   ```bash
   sudo nixos-rebuild dry-activate --flake .#hermes
   sudo nixos-rebuild switch --flake .#hermes
   ```

   Verify the new `hermes --version`, active `hermes-agent`, removed
   `hermes-backend`, `:9119/api/status` reporting `auth_required: true` and
   `auth_providers: ["basic"]`, and `:8642` still working.

## Connect Hermes Desktop interactively

On `amd-workstation` and later `x1`:

1. Launch Hermes Desktop.
2. Open **Settings → Machines → Saved connections → Add connection**.
3. Choose **Remote machine**:
   - **Name:** `hermes`
   - **Machine URL:** `http://100.70.193.47:9119` (or `http://hermes.allosaurus-cod.ts.net:9119`)
   - **Authentication:** **Sign in**
4. Sign in with the VM's existing basic-auth username/password.
5. Click **Test** (expect "Reachable"), then **Save connection**. Optionally
   make Hermes the primary machine.

The saved connection and credentials stay in app-owned state under
`~/.config/hermes` (`gateway-connections.json`, `gateway-connection-tokens.json`),
not in Nix or sops.
