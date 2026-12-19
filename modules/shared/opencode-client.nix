{hostUser, ...}: {
  # Local empty mirror of the headless OpenCode v2 server's /workspace root on
  # pve. The v2 client sends its local cwd as the server-side session location,
  # so the interactive user creates /workspace/<repo> locally and cds there
  # before invoking `opencode-remote` to target server projects. Real files live
  # in the pve container, not in this mirror.
  systemd.tmpfiles.rules = [
    "d /workspace 0755 ${hostUser.name} ${hostUser.group} -"
  ];
}
