{
  pkgs,
  claudeCodePackage,
  ...
}: {
  # Headless CLI/dev toolchain for the WSL host — no GUI apps.
  # git is provided by git.nix, taskwarrior by taskwarrior.nix, opencode by opencode.nix.
  # claudeCodePackage comes from the claude-code-nix flake input (hourly-updated
  # native binary) rather than nixpkgs, which lags upstream Claude Code releases.
  home.packages = with pkgs;
    [
      neovim
      wget
      ookla-speedtest # official Ookla CLI (unfree; hosts set allowUnfree), binary is `speedtest`
      direnv
      git-lfs
      forgejo-cli # fj
      tree-sitter
      dig
      ffmpeg
      pyright
      lua-language-server
      ruff
      stylua
      nixd
      nixfmt
      tre-command
      libredwg # dwg2dxf / dwgread: convert AutoCAD DWG (incl. R2018) to DXF for ezdxf/GDAL
    ]
    ++ [claudeCodePackage];
}
