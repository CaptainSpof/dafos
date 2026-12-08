{
  config,
  lib,
  namespace,
  pkgs,
  ...
}:

let
  inherit (lib.${namespace}) enabled disabled;
  inherit (lib) mkForce;
in
{
  imports = [
    ./hardware.nix
    ./disko.nix
    ./disko-backup.nix
  ];

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # Rootless Traefik owns :80 and :443 on this host (see the matching
  # ip_unprivileged_port_start in hardware.nix). Home-manager cannot open the
  # system firewall, so the ports are declared here rather than riding along
  # with whichever service module happens to want them.
  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  # norish (on dafpi) uses this host's Ollama for its 7B model, which dafpi
  # cannot load without resetting. Ollama has no authentication: let dafpi's
  # LAN address alone in.
  networking.firewall.extraCommands = ''
    iptables -w -A nixos-fw -p tcp -s 192.168.0.15 --dport 11434 -j nixos-fw-accept
  '';

  # we don't need no education
  documentation.enable = false;
  documentation.man.cache.enable = false;
  documentation.nixos.enable = false;

  # disable sleep
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # Rootless podman's network helper (pasta) copies the host's addresses when
  # the first container creates the rootless netns. If 192.168.0.10 is not up
  # yet it falls back to a link-local tap0, `host.containers.internal` times
  # out from every container, and Traefik answers 504 for every native service
  # until the whole user stack is stopped (2026-11-21).
  #
  # Every quadlet unit already Wants/After `podman-user-wait-network-online`,
  # but that waits for network-online.target, which is reached at once here
  # because NetworkManager-wait-online is masked. Make it wait for the address
  # blocky binds instead (same loop as blocky-wait-for-address; a user unit
  # cannot order after a system one). A drop-in in the unit's own `.service.d`,
  # so sd-switch sees it. The Traefik sockets activate podman-traefik.service,
  # which carries the same ordering. On timeout (90 s, upstream) the containers
  # still start, as before.
  home-manager.users.${config.${namespace}.user.name}.xdg.configFile."systemd/user/podman-user-wait-network-online.service.d/60-wait-for-lan-address.conf".text =
    let
      address = config.dafos.services.blocky.hostAddress;
      wait = pkgs.writeShellScript "podman-wait-for-lan-address" ''
        until ${pkgs.iproute2}/bin/ip -4 -o addr show to ${address} | ${pkgs.gnugrep}/bin/grep -q .; do
          ${pkgs.coreutils}/bin/sleep 0.5
        done
      '';
    in
    ''
      [Unit]
      Description=Wait for ${address} before rootless podman creates its network namespace

      [Service]
      ExecStart=
      ExecStart=${wait}
    '';

  # zigbee2mqtt reaches its coordinator over the LAN (tcp://192.168.0.100:6638).
  # Started before the lease it exits on ENETUNREACH, restarts 10 s later, and
  # its OnFailure alert pages the phones for nothing (2026-11-21). `Wants`, not
  # `Requires`: if the wait times out z2m still starts and retries as before.
  systemd.services.zigbee2mqtt = {
    wants = [ "blocky-wait-for-address.service" ];
    after = [ "blocky-wait-for-address.service" ];
  };

  system.activationScripts.setHomePermissions = ''
    chmod g+rx /home/daf
    # chgrp yahrr /home/daf
  '';

  # Server storage hygiene (dafoltop runs mostly headless/homelab).
  # Scoped to this host so the rest of the fleet keeps its defaults.

  # Cap the systemd journal (was uncapped -> grew to ~4G).
  services.journald.settings.Journal.SystemMaxUse = "500M";

  # Keep fewer generations than the module default (--keep 15 --keep-since 14d).
  programs.nh.clean.extraArgs = mkForce "--keep 5 --keep-since 7d";

  # Match the bootloader entry limit to the generations we actually keep.
  boot.loader.systemd-boot.configurationLimit = mkForce 5;

  dafos = {
    archetypes = {
      workstation = enabled;
    };

    apps = {
      qbittorrent = lib.mkForce disabled;
    };

    desktop.niri.enable = mkForce false;

    # The i7-8550U is 4 cores / 8 threads at 15 W, and the box is also serving
    # home-assistant, immich and ollama off ~8 GB of free RAM. Two builds of two
    # cores keeps a rebuild to half the threads instead of all of them, so the
    # services stay responsive while it churns.
    nix = {
      max-jobs = 2;
      cores = 2;

      # daf is not a trusted-user here, so it cannot import unsigned paths or
      # hand the daemon arbitrary settings. Deploys from dafbox still work
      # because dafbox signs what it builds.
      trust-user = false;
      signing.trusted-keys = [ "dafbox-1:YiMcTQla/fn9tgjxQHISrZD89MJosLDWlywwP9DLupY=" ];
    };

    display-managers = {
      enable = true;
      defaultSession = "plasma";
      autoLogin = {
        enable = true;
        user = config.${namespace}.user.name;
      };
    };

    services = {
      blocky = {
        enable = true;
        hostAddress = "192.168.0.10";
        # Services hosted on dafpi resolve there (derived from its config).
        peers = [ "dafpi" ];
        # Tailnet clients away from home, through the Tailscale split DNS
        # entry `daftdaf.dev` -> 100.70.68.47 (admin console).
        tailnet = {
          address = "100.70.68.47";
          peerAddresses.dafpi = "100.68.21.74";
        };
      };
      home-assistant = enabled;
      # System sendmail through the Brevo relay (login and key in sops).
      msmtp = enabled;
      # Disk and failed-unit alerts, relayed to the phones by home-assistant.
      alerting = {
        enable = true;
        # The dock disks sit behind a USB bridge that smartd's device scan skips.
        smartd.satDevices = [
          "/dev/disk/by-id/ata-ST4000VN000-2AH166_WDH0Y1ZZ"
          "/dev/disk/by-id/ata-SAMSUNG_HD103SI_S1XGJ9BS808765"
        ];
      };
      # dafpi runs gatus, which cannot report its own death: watch it from here
      # (ping + its blocky answering), alert after 3 failed minutes.
      host-watch = {
        enable = true;
        targets.dafpi = {
          address = "192.168.0.15";
          dnsName = "home.${config.dafos.user.domain}";
        };
      };
      # Nightly encrypted restic backup of the state that cannot be regenerated, to
      # the Samsung in the dock (see flake-modules/services/backup/README.md).
      backup = {
        enable = true;
        extraPaths = [
          "/home/daf/Documents"
          # Undeclared-by-design local libraries (grimmory, bookorbit, and the
          # retired Calibre-Web Automated one until its data is dropped).
          "/mnt/calibre"
          "/mnt/grimmory"
          "/mnt/bookorbit"
          # BookOrbit's audiobook library (shared with grimmory); unlike the rest
          # of /mnt/data it is not re-downloadable media.
          "/mnt/data/Audio/Audiobooks"
        ];
      };
      # Serves dafpi's restic repository (append-only) on the backup disk.
      backup-server = {
        enable = true;
        clients.dafpi.sopsFile = ../../../secrets/dafpi/restic.yaml;
      };
      # Both repositories summed up for Glance's Monitoring page.
      backup-status = enabled;
      # Read-only NFS export of the media pool for dafbox. LAN first (works without
      # tailscale), tailnet as a second path. See modules/nixos/services/media-export.
      media-export = {
        enable = true;
        lanClients = [ "192.168.0.12" ];
        tailnetClients = [ "100.106.29.60" ];
      };
      # Zone/room editor for the Everything Presence Lite sensors; talks to the
      # local home-assistant over its API (token in
      # secrets/dafoltop/everything-presence.yaml).
      everything-presence-zone-configurator = {
        enable = true;
        # Pinned because upstream's auto-detection only skips docker/br-/veth/tun/wg
        # interfaces: on this host it can just as easily hand a sensor the podman
        # bridge or tailnet address for an OTA download.
        firmware.lanIp = "192.168.0.10";
      };
      ollama = {
        enable = true;
        # Bound wide (not 127.0.0.1) so rootless containers (Dynacat's health
        # check) reach it via host.containers.internal, and dafpi's norish over
        # the LAN; the firewall keeps it to podman+ and dafpi only.
        host = "0.0.0.0";
        openFirewallForPodman = true;
        models = [
          "qwen2.5:3b" # Home Assistant notification blurbs
          "qwen2.5:7b" # norish AI on dafpi (needs stricter JSON-schema adherence)
          "qwen2.5vl:3b" # karakeep image tagging on dafpi
        ];
      };
      immich = {
        enable = true;
        # Originals on the 4 TB media disk, regenerable data on the NVMe /home
        # (~0.7 MB of thumbnails per photo outgrows the root). Both are bind
        # mounts over /var/lib/immich, and Immich fails closed when one is missing.
        originalsPath = "/mnt/data/immich";
        derivedPath = "/home/immich-data";
      };
      # immich-kiosk: migrated to the rootless nps stack (home-manager module)
      printing = disabled;
      # syncthing = enabled;
    };

    suites = {
      desktop = enabled;
      yahrr = enabled;
      common = disabled;
      common-slim = enabled;
      # Only opens dev-server ports here (qmk and podman are off), which a
      # server has no use for.
      development = mkForce disabled;
    };

    system = {
      kanata = enabled;

      networking = {
        enable = true;
        optimizeTcp = true;
      };
    };
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "23.11"; # Can't touch this 🔨
}
