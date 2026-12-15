{config, ...}: {
  # Hermes Desktop only — no local gateway/backend service. State lives under
  # ~/.config/hermes (the HM module reads hermesHome even when the service is
  # disabled and puts it in the desktop launcher's HERMES_HOME).
  services.hermes-agent.hermesHome = "${config.home.homeDirectory}/.config/hermes";
  programs.hermes-agent.desktop.enable = true;
}
