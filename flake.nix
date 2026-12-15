{
  description = "NixOS system configuration with Hyprland";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # azure-cli only, for the wsl host. Pinned to the nixpkgs rev before the
    # invoke 3.x bump, which marks python3Packages.fabric (an azure-cli dep)
    # broken. Drop this input once azure-cli evaluates on nixos-unstable again.
    nixpkgs-azure-cli.url = "github:nixos/nixpkgs/55bfb4d7437bd4e09ab7cba58a43bd68eb310044";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprland.url = "github:hyprwm/Hyprland";
    hyprland.inputs.nixpkgs.follows = "nixpkgs";
    hypr-binds = {
      url = "github:hyprland-community/hypr-binds";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    claude-code-nix = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    qmd = {
      url = "github:tobi/qmd";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Renamed upstream: AvengeMedia/DankMaterialShell -> duxlabs-dev/dux-shell.
    # GitHub still redirects the old name, but only until it doesn't.
    dms = {
      url = "github:duxlabs-dev/dux-shell/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Upstream release, not nixpkgs: the packaged bootvine is 0.1.5 and kmscon
    # support only arrived in 0.1.6. The v0.2.0 module carries its own
    # `disabledModules` for services/system/bootvine.nix, so importing it
    # replaces the nixpkgs one rather than colliding with it.
    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine?rev=1859abddbea460686ce12e84581a3ef2116190fe";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Hermes Desktop. Deliberately not following nixpkgs: upstream builds its
    # uv2nix/pnpm packages against its own locked inputs.
    hermes-agent.url = "github:NousResearch/hermes-agent";
  };

  # `inputs@` binds the whole input set alongside the individual names, so
  # inputs that are not valid Nix identifiers (nixpkgs-azure-cli) can still be
  # passed down. Do NOT reach for `self.inputs` inside a module instead: self
  # refers to these very outputs, so it re-enters evaluation and nix reports
  # infinite recursion.
  outputs = inputs @ {
    self,
    nixpkgs,
    home-manager,
    hyprland,
    hypr-binds,
    sops-nix,
    nixos-wsl,
    claude-code-nix,
    qmd,
    dms,
    bootvine,
    hermes-agent,
    ...
  }: let
    hosts = {
      thinkpad = {
        user = {
          name = "cody";
          group = "users";
          home = "/home/cody";
          description = "Cody";
          extraGroups = [];
        };
      };
      amd-workstation = {
        hermesDesktop = true;
        user = {
          name = "cody";
          group = "users";
          home = "/home/cody";
          description = "Cody";
          extraGroups = [];
        };
      };
      x1 = {
        hermesDesktop = true;
        user = {
          name = "cody";
          group = "users";
          home = "/home/cody";
          description = "Cody";
          extraGroups = [];
        };
      };
      wsl = {
        wsl = true;
        homeModule = ./home-wsl.nix;
        user = {
          name = "cody";
          group = "users";
          home = "/home/cody";
          description = "Cody";
          extraGroups = [];
        };
      };
    };

    makeHostConfig = hostName: hostData: let
      isWsl = hostData.wsl or false;
    in
      nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules =
          [
            ./hosts/${hostName}/system.nix
            home-manager.nixosModules.home-manager
            sops-nix.nixosModules.sops
          ]
          ++ nixpkgs.lib.optional isWsl nixos-wsl.nixosModules.default
          ++ nixpkgs.lib.optional (!isWsl) bootvine.nixosModules.default
          ++ [
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.${hostData.user.name} = {
                imports =
                  [
                    (hostData.homeModule or ./home.nix)
                    sops-nix.homeManagerModules.default
                    qmd.homeModules.default
                  ]
                  ++ nixpkgs.lib.optional (!isWsl) hypr-binds.homeManagerModules.x86_64-linux.default
                  ++ nixpkgs.lib.optional (!isWsl) dms.homeModules.dank-material-shell
                  ++ nixpkgs.lib.optional (hostData.hermesDesktop or false) hermes-agent.homeManagerModules.default
                  ++ nixpkgs.lib.optional (hostData.hermesDesktop or false) ./modules/home/hermes.nix;
                _module.args = {
                  inherit self;
                  hostName = hostName;
                  hostUser = hostData.user;
                  claudeCodePackage = claude-code-nix.packages.x86_64-linux.claude-code;
                };
              };
            }
            {_module.args = {inherit hyprland self;};}
          ];
        specialArgs = {
          inherit hyprland self;
          hostUser = hostData.user;
          azureCliPackage = inputs.nixpkgs-azure-cli.legacyPackages.x86_64-linux.azure-cli;
        };
      };
  in {
    formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.alejandra;

    nixosModules = {
      hyprspace = import ./modules/shared;
    };

    nixosConfigurations = nixpkgs.lib.mapAttrs makeHostConfig hosts;
  };
}
