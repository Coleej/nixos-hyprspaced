{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.hyprspace.services;
in {
  options.hyprspace.services = {
    enable = lib.mkEnableOption "Shared baseline services (pipewire, flatpak, polkit, sudo)";
    openssh.enable = lib.mkEnableOption "OpenSSH server";
    tlp.enable = lib.mkEnableOption "TLP power management (recommended for laptops)";
  };

  config = lib.mkIf cfg.enable {
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };

    # `services.pipewire.jack.enable` is deprecated (it put pipewire's libjack
    # on the global LD_LIBRARY_PATH). Install the pw-jack wrapper from the
    # package's jack output instead and run JACK clients through it, e.g.
    # `pw-jack ardour`.
    environment.systemPackages = [pkgs.pipewire.jack];

    services.flatpak.enable = true;
    security.polkit.enable = true;
    security.rtkit.enable = true;
    security.sudo.wheelNeedsPassword = false;

    services.udisks2.enable = true;
    services.gvfs.enable = true;
    services.tumbler.enable = true;
    services.blueman.enable = true;
    services.avahi = {
      enable = true;
      nssmdns4 = true;
    };
    services.gnome.gnome-keyring.enable = true;

    security.pam.services.greetd.enableGnomeKeyring = true;
    security.pam.services.login.enableGnomeKeyring = true;
    security.pam.services.hyprlock.enableGnomeKeyring = true;

    services.openssh.enable = lib.mkIf cfg.openssh.enable true;

    services.tlp = lib.mkIf cfg.tlp.enable {
      enable = true;
      settings = {
        START_CHARGE_THRESH_BAT0 = 40;
        STOP_CHARGE_THRESH_BAT0 = 80;
      };
    };

    # Evolution mail client
    programs.evolution.enable = true;
  };
}
