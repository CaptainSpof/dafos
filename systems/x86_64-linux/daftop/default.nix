{
  config,
  lib,
  inputs,
  namespace,
  ...
}:

let
  inherit (lib.${namespace}) enabled;
in
{
  imports = [
    ./hardware.nix
    inputs.punktfunk.nixosModules.default
  ];

  # Streams games from the punktfunk host on dafbox; mDNS finds it on the LAN.
  services.punktfunk.client = {
    enable = true;
    openFirewall = true;
  };

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # vsock transport for Claude Desktop's Cowork VM (claude-desktop-fhs)
  boot.kernelModules = [ "vhost_vsock" ];

  # Memory history (sar -r) to size the replacement laptop's RAM: 16 vs 32 GB.
  # shortcut: drop once the Framework is ordered.
  services.sysstat.enable = true;

  dafos = {
    archetypes = {
      workstation = enabled;
      gaming = enabled;
    };

    apps = {
      qbittorrent = enabled;
    };

    display-managers = {
      enable = true;
      defaultSession = "niri";
      autoLogin = {
        enable = true;
        user = config.${namespace}.user.name;
      };
      dms-greeter.enable = true;
    };

    hardware = {
      cpu.amd = enabled;
      gpu.amd.enable = true;
    };

    security = {
      sudo-rs = enabled;
    };

    # services.syncthing = enabled;
    services.sunshine = enabled;
    # Backs the DMS proofreader plugin (localhost only).
    services.languagetool = enabled;

    suites = {
      desktop = enabled;
      development = {
        enable = true;
        podman = enabled;
      };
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
