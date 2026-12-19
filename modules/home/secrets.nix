{config, ...}: {
  sops = {
    age.keyFile = "/home/cody/.config/sops/age/keys.txt";
    defaultSopsFile = ../../secrets/secrets.yaml;
    secrets = {
      nextcloud_password = {};
      taskchampion_secret = {};
      hermes_api_server_key = {};
      # Password for the headless OpenCode v2 server on pve, consumed only by
      # the `opencode-remote` wrapper. Created by the user's sops-nix service,
      # so it is owned by the interactive user with mode 0400.
      "opencode/client-password" = {
        mode = "0400";
      };
    };
  };
}
