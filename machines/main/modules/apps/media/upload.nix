{
  config,
  pkgs,
  ...
}: let
  user = "media-upload";
  # The upload user is jailed here and only sees the media folder, bind-mounted at /media.
  # It can make new folders there to use as extra Jellyfin libraries.
  chroot = "/srv/media-upload";
  library = "/spare/data/media";
  # The key is only accepted from Netbird peers
  allowedFrom = "100.64.0.0/10";
  # SFTP requests the upload user can't make, so a leaked key can't delete, move or link anything in the library
  deniedRequests = "remove,rmdir,rename,posix-rename,symlink,hardlink";
in {
  # Public key of the server that uploads, asked for on the first deploy
  clan.core.vars.generators.media-upload = {
    prompts.public-key = {
      description = "SSH public key of the server uploading to Jellyfin (the line in the .pub file)";
      type = "line";
    };
    files.public-key.secret = false;
    script = ''
      if ! ssh-keygen -l -f $prompts/public-key > /dev/null; then
        echo "Input isn't an SSH public key" >&2
        exit 1
      fi
      tr -d '\n' < $prompts/public-key > $out/public-key
    '';
    runtimeInputs = [pkgs.openssh pkgs.coreutils];
  };

  users.users.${user} = {
    isSystemUser = true;
    group = "media";
    openssh.authorizedKeys.keys = [
      ''from="${allowedFrom}",restrict ${config.clan.core.vars.generators.media-upload.files.public-key.value}''
    ];
  };

  # SFTP only (modern scp uses SFTP too), no shell or forwarding.
  # Uploads land in the library and are picked up by the hourly ClamAV scan in scanning.nix.
  services.openssh.extraConfig = ''
    Match User ${user}
      AuthenticationMethods publickey
      ChrootDirectory ${chroot}
      ForceCommand internal-sftp -d /media -u 0002 -l INFO -P ${deniedRequests}
      PermitTTY no
      AllowTcpForwarding no
      AllowStreamLocalForwarding no
      AllowAgentForwarding no
      X11Forwarding no
      PermitTunnel no
    Match all
  '';

  # ChrootDirectory must be owned by root and not writable by anyone else
  systemd.tmpfiles.rules = ["d ${chroot} 0755 root root - -"];

  fileSystems."${chroot}/media" = {
    device = library;
    fsType = "none";
    options = ["bind" "nofail" "x-systemd.requires-mounts-for=${library}"];
  };
}
