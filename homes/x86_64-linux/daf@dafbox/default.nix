{
  lib,
  config,
  inputs,
  pkgs,
  namespace,
  ...
}:

let
  inherit (lib.${namespace}) enabled;

  firefox-pkg = config.${namespace}.programs.graphical.browsers.firefox.package;
in
{
  # Reports outdated Nexus Mods archives (see packages/nexus-mod-check).
  home.packages = [
    pkgs.${namespace}.nexus-mod-check
    pkgs.${namespace}.deck-audio # Stream Deck Audio page
  ];

  dafos = {
    user = {
      enable = true;
      inherit (config.snowfallorg.user) name;
    };

    desktop = {
      # M27Q — the monitor Remote Play should stream (headless portal pick).
      niri.screencastOutput = "DP-2";

      dms = {
        hiddenTrayIds = [
          "MoonDeckBuddy"
          "Sunshine"
          "dank-calendar"
          "punktfunk-tray"
          "sonora"
          "tray-icon tray app opendeck"
          "vicinae"
        ];

        # Main bar everywhere; the vertical utility bar only on the secondary
        # LG panel, so it never covers the M27Q that games and Remote Play
        # stream from.
        bar.configs = with config.${namespace}.desktop.dms.bar.parts; [
          mainBar
          (
            sideBar
            // {
              screenPreferences = [
                {
                  name = "HDMI-A-1";
                  model = "LG IPS FULLHD";
                }
              ];

              # Same look as daftop's (the fleet piece as-is, pomodoro parked at
              # the top); a desk machine just hangs more off it. Not
              # click-through: with autoHide that only reveals the bar from a
              # thin strip at the screen edge.
              centerWidgets = [
                {
                  id = "notepadButton";
                  enabled = true;
                }
                {
                  id = "proofreader";
                  enabled = true;
                }
                {
                  id = "colorPicker";
                  enabled = true;
                }
                {
                  id = "wallpaperDiscovery";
                  enabled = true;
                }
                {
                  id = "dankKDEConnect";
                  enabled = true;
                }
                {
                  id = "dankClight";
                  enabled = true;
                }
                {
                  id = "tailscale";
                  enabled = true;
                }
                {
                  id = "homeAssistantMonitor";
                  enabled = true;
                }
              ];
              rightWidgets = [
                {
                  id = "idleInhibitor";
                  enabled = true;
                }
                {
                  id = "systemTray";
                  enabled = true;
                }
                {
                  id = "keyboard_layout_name";
                  enabled = true;
                  keyboardLayoutNameCompactMode = true;
                }
                {
                  id = "clipboard";
                  enabled = true;
                }
                {
                  id = "vpn";
                  enabled = true;
                }
              ];
            }
          )
        ];

        # Written by `dms-save-widget-positions`.
        desktopWidgetPositions = ./dms-widget-positions.json;

        dockApps = [
          "${toString firefox-pkg.meta.mainProgram}"
          "emacs"
          "steam"
          "org.wezfurlong.wezterm"
          "org.kde.dolphin"
          "vesktop"
        ];
      };

      plasma = {
        themeSwitcher = false;
        config.screenlocker = {
          enable = false;
          lockOnResume = false;
        };
        config.powerdevil.autoSuspend.action = "nothing";
        panels = {
          topPanel = {
            maxLength = 2000;
            minLength = 2000;
          };
          leftPanel.launchers = [
            "applications:org.kde.dolphin.desktop"
            "applications:${toString firefox-pkg.meta.mainProgram}.desktop"
            "applications:org.wezfurlong.wezterm.desktop"
            "applications:emacs.desktop"
            "applications:steam.desktop"
            "applications:vesktop.desktop"
          ];
        };
      };
    };

    services.kanata-notify = enabled;

    # The desk heating follows whether dafbox is in use
    # (flake-modules/services/desk-presence.nix).
    services.desk-presence = enabled;

    # Nexus Mods "Mod manager download" links download straight to
    # ~/Downloads/mods (flake-modules/programs/modctl.nix).
    programs.modctl = enabled;

    services.sops.sshKeyPaths = [ "${config.home.homeDirectory}/.ssh/daf@dafbox.pem" ];

    system.xdg = enabled;

    programs = {

      ai = {
        enable = true;
        claude.code = enabled;
        claude.desktop = enabled;
        antigravity.cli = enabled;
        pi = enabled;
      };

      graphical = {
        apps.handy = enabled;
        apps.orca-slicer = enabled;
        apps.solidcraft = enabled;
        apps.snapmaker-orca = enabled;
        browsers = {
          firefox = {
            enable = true;
            # package = inputs.firefox.packages.${pkgs.stdenv.hostPlatform.system}.firefox-nightly-bin;
            gpuAcceleration = true;
            hardwareDecoding = true;
            settings = {
              # "dom.ipc.processCount.webIsolated" = 9;
              # "dom.maxHardwareConcurrency" = 16;
              # "media.ffvpx.enabled" = false;
              "media.hardware-video-decoding.force-enabled" = true;
              "media.hardwaremediakeys.enabled" = true;
            };
          };
        };
      };

      terminal = {
        tools = {
          ssh = enabled;
        };
      };
    };

    suites = {
      common = enabled;
      desktop = enabled;

      development = {
        enable = true;
        aws.enable = true;
        podman.enable = true;
      };

      games = {
        enable = true;
        lutris = enabled;
        ryubing = enabled;
      };

      graphics = {
        enable = true;
        drawing = enabled;
        vector = enabled;
        whiteboard = enabled;
      };

      music = {
        enable = true;
        sonora = enabled;
      };
      office = enabled;
      photo = enabled;
      social = enabled;
      video = enabled;
    };
  };

  # Spelling/grammar scratchpad (github:CaptainSpof/dms-proofreader), checked
  # by the local LanguageTool (dafos.services.languagetool on this host).
  programs.dms-proofreader.enable = true;

  # The DMS sidebar, RER tab included: this host's user key opens the PRIM
  # token.
  dafos.desktop.dms.sidebar = {
    enable = true;
    rer = true;
  };

  # Elgato Stream Deck MK.2 (15 keys), github:missmoode/nix-opendeck (udev rules
  # in the dafbox system config). Plugins are store links; profiles, icons and
  # the HA plugin's token stay in ~/.config/opendeck, edited in place.
  programs.opendeck = {
    enable = true;
    plugins = [
      inputs.opendeck.legacyPackages.${pkgs.stdenv.hostPlatform.system}.opendeck-plugins.cgiesche.homeassistant
      pkgs.${namespace}.opendeck-dafos
    ];
  };
  systemd.user.services.opendeck = {
    Unit = {
      Description = "OpenDeck (Stream Deck)";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${lib.getExe config.programs.opendeck.package} --hide";
      # Key commands are bare names (dms, wpctl, screenshot-ocr).
      Environment = [
        "PATH=/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin"
      ];
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Same biri build as the system (systems/x86_64-linux/dafbox); the config
  # is validated against it.
  programs.niri.package = lib.mkForce inputs.biri.packages.${pkgs.stdenv.hostPlatform.system}.niri;

  # biri-only options niri-flake's typed settings don't know: a raw KDL
  # include (a store path, so `niri validate` checks it at build time).
  # Overview zoom presets. niri binds can't depend on the overview state, so
  # Mod+wheel runs a script: zoom while the overview is open, switch
  # workspace otherwise (overrides the Mod+wheel binds of the niri module).
  programs.niri.settings.includes =
    let
      niri = lib.getExe config.programs.niri.package;
      wheel = pkgs.writeShellScript "niri-mod-wheel" ''
        if ${niri} msg --json overview-state | ${lib.getExe pkgs.jq} -e .is_open >/dev/null; then
          [ "$1" = up ] && action=overview-zoom-in || action=overview-zoom-out
        else
          action=focus-workspace-$1
        fi
        exec ${niri} msg action "$action"
      '';
    in
    lib.mkAfter [
      {
        path = "${pkgs.writeText "biri.kdl" ''
          overview {
              zoom-presets 0.5 0.25 0.1
          }
          binds {
              Mod+WheelScrollUp cooldown-ms=150 { spawn "${wheel}" "up"; }
              Mod+WheelScrollDown cooldown-ms=150 { spawn "${wheel}" "down"; }
          }
        ''}";
      }
    ];

  programs.niri.settings.input = {
    tablet = {
      map-to-output = "DP-2";
    };
  };

  programs.niri.settings.outputs = {
    "DP-2" = {
      mode = {
        width = 2560;
        height = 1440;
        refresh = 170.001;
      };
      scale = 1.25;
      position = {
        x = 0;
        y = 0;
      };
      # Always-on VRR flickers at idle desktop frame rates; only games
      # (window rule in modules/home/desktop/niri) turn it on.
      variable-refresh-rate = "on-demand";
    };
    "HDMI-A-1" = {
      mode = {
        width = 1920;
        height = 1080;
        refresh = 74.973;
      };
      scale = 1.0;
      position = {
        x = 2048;
        y = 0;
      };
    };
  };
}
