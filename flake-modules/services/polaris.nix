# Polaris game stream host (https://github.com/papi-ux/polaris), on trial as a
# Sunshine replacement. Its upstream modules are reused by path; the packages
# are built against our pkgs with CUDA off (the fleet is AMD, and upstream's
# overlay hardcodes cudaSupport = true).
#
# Upstream's default "gamescope_stream" mode streams a private headless
# gamescope, not the niri desktop, so it does not depend on the compositor.
{ inputs, ... }:
let
  src = inputs.polaris;
in
{
  flake.modules.nixos.polaris =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      cfg = config.dafos.services.polaris;

      packages = {
        package =
          (pkgs.callPackage "${src}/nix/packages/polaris-stream" {
            # Same tag as the `polaris` input, with the third-party submodules
            # the input can't carry (see flake.nix). Bump both together.
            polarisSrc = pkgs.fetchgit {
              url = "https://github.com/papi-ux/polaris";
              rev = "5d29d3c17d58e70968276ac1adcb2e068338b8a3"; # v1.5.0
              fetchSubmodules = true;
              hash = "sha256-fGF5Jszqay85dRZLaJaciiG/sZ04O+jzCLa51PPleEs=";
            };
            cudaSupport = false;
          }).overrideAttrs
            (old: {
              # Upstream only adds vulkan-headers alongside CUDA, but cmake
              # find_package(Vulkan)s unconditionally.
              buildInputs = old.buildInputs ++ [ pkgs.vulkan-headers ];
              # The HM module's polaris-gamescope-session wrapper (it exports
              # POLARIS_GAMESCOPE_BIN) must shadow the package's own copy.
              meta = old.meta // {
                priority = 6;
              };
            });
        packageGamescope =
          (pkgs.callPackage "${src}/nix/packages/gamescope-polaris" { }).overrideAttrs
            (old: {
              # Its gamescope master wants wlroots 0.19; nixpkgs' gamescope (the
              # base it overrides) moved to wlroots_0_20 in 2026-12, so meson
              # fell back to the vendored subproject and its missing deps.
              buildInputs = old.buildInputs ++ [ pkgs.wlroots_0_19 ];
            });
        packagePortal = pkgs.callPackage "${src}/nix/packages/xdg-desktop-portal-gamescope" { };
      };

      # Upstream's HM module, with its scripts built under a shellcheck that
      # tolerates SC2030/SC2031 (info-level subshell-export notes in
      # polaris-gamescope-session that our newer shellcheck makes fatal).
      # It also puts pkgs.steam in home.packages, which shadows the system
      # Steam on PATH (autostart included) and drops its extest preload, so
      # hand it the system package instead.
      # The gamescope session gets that Steam minus extest, ahead on its PATH:
      # gamescope's own Xwayland takes XTest natively, and extest there finds
      # no WAYLAND_DISPLAY and aborts Steam on the first trackpad motion.
      steamNoExtest = config.programs.steam.package.override (prev: {
        extraEnv = removeAttrs (prev.extraEnv or { }) [ "LD_PRELOAD" ];
      });

      hmModule =
        { pkgs, ... }@args:
        import "${src}/nix/modules/home-manager.nix" (
          args
          // {
            pkgs = pkgs // {
              steam = config.programs.steam.package;
              writeShellApplication =
                app:
                pkgs.writeShellApplication (
                  app
                  // lib.optionalAttrs (app.name == "polaris-gamescope-session") {
                    runtimeInputs = app.runtimeInputs ++ [ steamNoExtest ];
                  }
                  // {
                    excludeShellChecks = (app.excludeShellChecks or [ ]) ++ [
                      "SC2030"
                      "SC2031"
                    ];
                  }
                );
            };
          }
        )
        // {
          _file = "${src}/nix/modules/home-manager.nix";
        };
    in
    {
      options.dafos.services.polaris = {
        enable = lib.mkEnableOption "the Polaris game stream host";
        gpu = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "1002:747e";
          description = ''
            PCI vendor:device of the GPU the headless gamescope renders on.
            null keeps the OS device order, which on hosts with an iGPU can
            pick the iGPU. The encoder GPU is chosen separately in the web UI.
          '';
        };
        port = lib.mkOption {
          type = lib.types.port;
          default = 47989;
          description = ''
            GameStream base port; the others are offsets from it, as in
            Sunshine. Move it off the default to run alongside Sunshine, then
            add the host in Moonlight as `<ip>:<port>`.
          '';
        };
        name = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "dafbox-polaris";
          description = ''
            Host name Moonlight shows once paired. null keeps the hostname,
            the same as a Sunshine on the same host. The mDNS instance name
            stays the hostname regardless; avahi renames the second publisher
            "<host> #2", which is harmless.
          '';
        };
      };

      # Upstream's nix/modules/nixos.nix, inlined: it declares
      # `services.polaris`, which nixpkgs already owns (the music server).
      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = !config.services.sunshine.enable || config.services.sunshine.settings.port != cfg.port;
            message = "Polaris and Sunshine share a GameStream base port; move dafos.services.polaris.port.";
          }
        ];

        environment.systemPackages = builtins.attrValues packages;

        hardware.uinput.enable = true;
        boot.kernelModules = [ "uhid" ];
        services.udev.packages = [ packages.package ];

        # Discovery (_nvstream); the avahi aspect already enables publishing.
        dafos.services.avahi.enable = lib.mkDefault true;

        # Offsets from the base port, as in nixpkgs' sunshine module.
        networking.firewall = {
          allowedTCPPorts = map (o: cfg.port + o) [
            (-5)
            0
            1
            21
          ];
          allowedUDPPorts = map (o: cfg.port + o) [
            9
            10
            11
            13
            21
          ];
        };

        users.users.${config.dafos.user.name}.extraGroups = [
          "audio"
          "uinput"
          "video"
          "render"
          "input"
        ];

        home-manager.users.${config.dafos.user.name} = hm: {
          imports = [ hmModule ];

          services.polaris = packages // {
            enable = true;
            preferVkDevice = cfg.gpu;
          };

          # Upstream seeds polaris.conf with encoder = nvenc. Seed the same file
          # with VAAPI first (only when missing, like upstream: the web UI owns
          # later edits), so the upstream seed step finds it and skips.
          home.activation.polarisConfSeedVaapi = hm.lib.hm.dag.entryBefore [ "polarisConfSeed" ] ''
            confdir="$HOME/.config/polaris"
            if [ ! -f "$confdir/polaris.conf" ]; then
              mkdir -p "$confdir"
              install -m 600 ${pkgs.writeText "polaris.conf" ''
                headless_mode = enabled
                linux_use_cage_compositor = enabled
                linux_prefer_gpu_native_capture = disabled
                linux_stream_mode = gamescope_stream
                capture = portal
                encoder = vaapi
                hevc_mode = 3
                av1_mode = 0
                stream_audio = enabled
                enable_pairing = enabled
                enable_discovery = enabled
                max_sessions = 2
              ''} "$confdir/polaris.conf"
            fi
          '';

          # Port and name are owned here, not by the web UI: rewritten on every
          # activation (polaris.service only reads them when it starts).
          home.activation.polarisConfOwned =
            let
              owned = {
                port = toString cfg.port;
              }
              // lib.optionalAttrs (cfg.name != null) { sunshine_name = cfg.name; };
            in
            hm.lib.hm.dag.entryAfter [ "polarisConfSeed" ] (
              ''
                conf="$HOME/.config/polaris/polaris.conf"
                polarisSet() {
                  if ${pkgs.gnugrep}/bin/grep -q "^$1 *=" "$conf"; then
                    ${pkgs.gnused}/bin/sed -i "s|^$1 *=.*|$1 = $2|" "$conf"
                  else
                    echo "$1 = $2" >> "$conf"
                  fi
                }
              ''
              + lib.concatStrings (
                lib.mapAttrsToList (k: v: ''
                  polarisSet ${k} ${lib.escapeShellArg v}
                '') owned
              )
            );
        };
      };
    };
}
