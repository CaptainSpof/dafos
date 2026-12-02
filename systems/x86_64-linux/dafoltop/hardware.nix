{
  config,
  lib,
  modulesPath,
  inputs,
  pkgs,
  ...
}:

let
  inherit (inputs) nixos-hardware;
  inherit (lib) getExe;

  freeboxHostname = "Freebox-Server.local";
  freeboxCifsOptions = [
    "sec=none"
    "uid=daf"
    "gid=yahrr"
    "file_mode=0775"
    "dir_mode=0775"
    "vers=3"
    # Freebox doesn't report stable server inode numbers; silences the
    # "Autodisabling server inode numbers"/"Hardlinks will not be recognized" warnings.
    "noserverino"
    "nounix"
    "x-systemd.automount"
    "noauto"
    "x-systemd.requires=wait-freebox-available.service"
    "x-systemd.after=wait-freebox-available.service"
  ];
in
{
  imports = with nixos-hardware.nixosModules; [
    (modulesPath + "/installer/scan/not-detected.nix")
    common-cpu-intel
    common-pc
    common-pc-ssd
    common-pc-laptop
  ];

  boot = {
    kernel.sysctl."net.ipv4.ip_unprivileged_port_start" = 80;
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [
      "tcp_bbr"
      "uhid"
    ];
    # The laptop is on AC 24/7; USB autosuspend dropping the mounted media
    # disk mid-scrub or mid-import is a real failure mode, not a theoretical
    # one, for a bus-powered-adjacent (dock-powered but bridge-negotiated)
    # device that's supposed to stay live.
    kernelParams = [ "usbcore.autosuspend=-1" ];

    initrd = {
      availableKernelModules = [
        "xhci_pci"
        "nvme"
        "usb_storage"
        "usbhid"
        "sd_mod"
        "rtsx_pci_sdmmc"
        "uhid"
      ];
      kernelModules = [ "kvm-intel" ];
    };
    # "btrfs" is for the USB-attached media disk (disko.nix); its root/nix are
    # ext4, so btrfs-progs was never on this host before.
    supportedFilesystems = [
      "cifs"
      "btrfs"
    ];
    extraModulePackages = [ ];
  };

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-uuid/0c5fdf84-5560-4d25-888b-1788147d0c2c";
      fsType = "ext4";
    };

    "/boot" = {
      device = "/dev/disk/by-uuid/D0D5-28D9";
      fsType = "vfat";
    };

    "/home" = {
      device = "/dev/disk/by-uuid/d5455556-00a8-401b-8c06-294f431fa6ee";
      fsType = "ext4";
    };

    "/mnt/audio" = {
      device = "//${freeboxHostname}/Freebox/Audio";
      fsType = "cifs";
      options = freeboxCifsOptions;
    };

    "/mnt/videos" = {
      device = "//${freeboxHostname}/Freebox/Vidéos";
      fsType = "cifs";
      options = freeboxCifsOptions;
    };

    "/mnt/yahrr" = {
      device = "//${freeboxHostname}/Freebox/yahrr";
      fsType = "cifs";
      options = freeboxCifsOptions;
    };
  };

  systemd.tmpfiles.rules = [
    # Book libraries (grimmory, bookorbit; calibre is Calibre-Web Automated's,
    # retired 2026-12 and kept until its data is dropped) on the root disk.
    # They existed only as container bind-mount sources, so a reinstall would
    # have produced empty libraries. Owners match what is on disk today.
    "d /mnt/calibre 0755 daf users - -"
    "d /mnt/grimmory 0755 daf root - -"
    "d /mnt/bookorbit 0755 daf root - -"
    # Immich's regenerable data (immich.derivedPath). /home is on the NVMe and
    # always mounted, so unlike the originals on /mnt/data these are safe to create.
    "d /home/immich-data 0755 root root - -"
    "d /home/immich-data/thumbs 0700 immich immich - -"
    "d /home/immich-data/encoded-video 0700 immich immich - -"
    "d /home/immich-data/backups 0700 immich immich - -"
  ];

  systemd.services.wait-freebox-available = {
    description = "Waiting for Freebox to become reachable.";
    wantedBy = [ "network-online.target" ];
    after = [ "network-online.target" ];
    requires = [ "network-online.target" ];

    serviceConfig = {
      ExecStart = "${getExe pkgs.bash} -c 'until ${getExe pkgs.unixtools.ping} -qW 1 -c1 ${freeboxHostname}; do sleep 1; done'";
      RemainAfterExit = "yes";
      TimeoutStopSec = 120;
      PrivateTmp = false;
      Type = "oneshot";
    };
  };

  # The dock's AX88179 ethernet chip (0b95:1790, the LAN and 192.168.0.10)
  # sometimes fails its driver probe at boot with -71 (EPROTO) and never gets
  # a network interface; replugging the dock always fixed it (3 of 4 boots on
  # 2026-11-21, kernel 7.3.5). USB_QUIRK_NO_LPM did not help. Cause unknown, so
  # this does in software what the replug does: if the chip still has no net
  # interface after a grace period, de-authorize and re-authorize it, which
  # re-enumerates it and probes the driver afresh. Up to 3 tries.
  systemd.services.ax88179-reprobe = {
    description = "Re-enumerate the dock's AX88179 NIC if its driver probe failed";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udevd.service" ];
    path = [ pkgs.coreutils ];
    environment.SYSFS = "/sys";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "5min";
    };
    script = ''
      # A probe that succeeds can take ~7 s (seen 2026-11-21): give it 30.
      has_net() { for i in $(seq 30); do [ -e "$1:1.0/net" ] && return 0; sleep 1; done; return 1; }
      for dev in "$SYSFS"/bus/usb/devices/*; do
        [ "$(cat "$dev/idVendor" 2>/dev/null):$(cat "$dev/idProduct" 2>/dev/null)" = 0b95:1790 ] || continue
        for try in 1 2 3; do
          has_net "$dev" && { echo "$dev: net interface present"; break; }
          echo "$dev: no net interface, re-enumerating (try $try)"
          echo 0 > "$dev/authorized"
          sleep 2
          echo 1 > "$dev/authorized"
        done
      done
    '';
  };

  swapDevices = [ ];

  # Pairs with the lan profile's routing domain below. The resolved module
  # validates DNSSEC strictly, daftdaf.dev is signed, and blocky's local answers
  # for it are not: without this, resolved rejects them ("no-signature") and the
  # host loses *.daftdaf.dev entirely (it did, briefly, on 2026-10-07). A
  # negative trust anchor turns validation off for this one zone, our own,
  # answered on the LAN by our own blocky; every other name stays validated.
  # resolved only reads anchors at start, hence the restart trigger.
  environment.etc."dnssec-trust-anchors.d/daftdaf.negative".text = "${config.dafos.user.domain}\n";
  systemd.services.systemd-resolved.restartTriggers = [
    config.environment.etc."dnssec-trust-anchors.d/daftdaf.negative".text
  ];

  networking = {
    # Enable DHCP on the wireless link
    useDHCP = lib.mkDefault true;
    enableIPv6 = false;

    # The Freebox hands 192.168.0.10 to this MAC, and blocky binds to that address
    # (dafbox uses it as its DNS server). The lease is keyed on the USB ethernet
    # adapter burned-in MAC, so a replacement adapter would otherwise come up with
    # a new address and take DNS down. Clone the old MAC onto whichever ethernet
    # device NetworkManager brings up. Wi-Fi has its own setting, unaffected.
    networkmanager.ethernet.macAddress = "00:e0:4c:36:02:d2";

    networkmanager.ensureProfiles.profiles.lan = {
      connection = {
        id = "lan";
        type = "ethernet";
        interface-name = "enp0s20f0u1u2";
        autoconnect-priority = 10;
        dns-over-tls = 0;
      };
      ethernet = { };
      ipv4 = {
        method = "auto";
        dns-search = "~${config.dafos.user.domain}";
      };
      ipv6.method = "disabled";
    };

    firewall.extraCommands = ''
      ip6tables -w -N dafos-ipv6-guard 2>/dev/null || ip6tables -w -F dafos-ipv6-guard
      ip6tables -w -A dafos-ipv6-guard -i lo -j ACCEPT
      ip6tables -w -A dafos-ipv6-guard -i tailscale0 -j ACCEPT
      ip6tables -w -A dafos-ipv6-guard -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
      ip6tables -w -A dafos-ipv6-guard -j DROP
      ip6tables -w -D INPUT -j dafos-ipv6-guard 2>/dev/null || true
      ip6tables -w -I INPUT -j dafos-ipv6-guard
    '';
    firewall.extraStopCommands = ''
      ip6tables -w -D INPUT -j dafos-ipv6-guard 2>/dev/null || true
      ip6tables -w -F dafos-ipv6-guard 2>/dev/null || true
      ip6tables -w -X dafos-ipv6-guard 2>/dev/null || true
    '';
  };

  hardware = {
    cpu.intel.updateMicrocode = true;
    graphics.enable = true;
    bluetooth.enable = true;
  };

  services.thermald.enable = true;

  # The USB media disk (disko.nix) is a single used drive with no redundancy;
  # a monthly scrub is the only thing that will notice it starting to rot.
  services.btrfs.autoScrub = {
    enable = true;
    fileSystems = [ "/mnt/data" ];
    interval = "monthly";
  };

  powerManagement = {
    cpuFreqGovernor = lib.mkDefault "ondemand";
    powertop.enable = true;
  };

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
