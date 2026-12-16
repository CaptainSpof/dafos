{
  config,
  lib,
  pkgs,
  namespace,
  ...
}:

let
  inherit (lib)
    concatStringsSep
    length
    mkIf
    remove
    optionalString
    pipe
    types
    ;
  inherit (lib.${namespace}) mkOpt mkBoolOpt;

  cfg = config.${namespace}.system.kanata;

  readPart = path: builtins.readFile (./. + "/${path}");

  defsrcFile = "defsrc/pc.kbd";
  baseFile = "deflayer/base_lt_hrm.kbd";
  symbolsFile = "deflayer/symbols_noop_num.kbd";
  navigationFile = "deflayer/navigation_vim.kbd";
  accentFile = "deflayer/accent.kbd";
  switcherFile = "deflayer/switcher.kbd";
  layoutAliasFile = "defalias/ergol_pc.kbd";
  accentAliasFile = "defalias/ergol_accent.kbd";
in
{
  options.${namespace}.system.kanata = {
    enable = mkBoolOpt false "Whether or not to configure kanata.";
    excludedDevices = mkOpt (types.listOf types.str) [
      "ZMK Project Kyria Keyboard"
      "Glove80 Keyboard"
      "MoErgo Glove80 Left Keyboard"
      "Logitech G502"
      "LogiOps Virtual Input"
      "Espanso virtual device"
      "WH-1000XM3 (AVRCP)"
      # Binepad BNR1 knob: its keymap lives in the Vial firmware.
      "Binepad BNR1"
      "Binepad BNR1 Keyboard"
      "Binepad BNR1 Consumer Control"
      "Binepad BNR1 System Control"
    ] "The devices to be excluded.";
    tapTimeout =
      mkOpt types.number 250
        "Arsenik tap_timeout: key must be pressed twice within this many ms to enable repetitions.";
    holdTimeout =
      mkOpt types.number 250
        "Arsenik hold_timeout: key must be held this many ms to become a layer shift.";
    longHoldTimeout =
      mkOpt types.number 300
        "Arsenik long_hold_timeout: slightly higher value for typing keys, to prevent unexpected hold effect.";
    tcpPort =
      mkOpt types.port 5829
        "Port for kanata's TCP server (localhost only). Used by the layer-change notifier to receive LayerChange events.";
  };

  config = mkIf cfg.enable {

    environment.systemPackages = with pkgs; [ kanata ];

    # GTK 3's built-in compose table predates <dead_circumflex> <period> = ·
    # (libX11's Compose, used by Qt/xkbcommon, has it), which the accent layer's
    # middle dot relies on: without this, Firefox/Emacs/GTK type "^." instead.
    # GTK 3 reads this file in addition to its own table, so nothing else changes.
    dafos.home.configFile."gtk-3.0/Compose".text = ''
      <dead_circumflex> <period> : "·" periodcentered
    '';

    # espanso's EVDEV backend opens keyboards only at start (no hotplug): a
    # reconnected Glove80 (excluded here, so read directly) or a restarted
    # kanata goes unseen until espanso restarts. Never match espanso's own
    # virtual device, which would restart it in a loop.
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="${
        concatStringsSep "|" ([ "kanata" ] ++ remove "Espanso virtual device" cfg.excludedDevices)
      }", TAG+="systemd", ENV{SYSTEMD_USER_WANTS}+="espanso-replug.service"
    '';

    services.kanata = {
      enable = true;

      keyboards."ergol" =
        let
          mkExcludedDevices =
            devices:
            let
              devicesString = pipe devices [
                (map (device: "\"" + device + "\""))
                (concatStringsSep " ")
              ];
            in
            optionalString ((length devices) > 0) "linux-dev-names-exclude (${devicesString})";
        in
        {
          # Localhost-only TCP server: kanata broadcasts {"LayerChange":{"new":...}}
          # on every layer change, consumed by the kanata-notify user service.
          port = cfg.tcpPort;

          extraDefCfg = ''
            ${mkExcludedDevices cfg.excludedDevices}
            linux-device-detect-mode keyboard-only
            process-unmapped-keys yes
          '';
          config = ''
            ;; Timing variables for tap-hold effects.
            (defvar
              tap_timeout       ${toString cfg.tapTimeout}
              hold_timeout      ${toString cfg.holdTimeout}
              long_hold_timeout ${toString cfg.longHoldTimeout}
            )

            ;; -- defsrc --
            ${readPart defsrcFile}

            ;; -- base layer --
            ${readPart baseFile}

            ;; -- symbols layer --
            ${readPart symbolsFile}

            ;; -- navigation layer --
            ${readPart navigationFile}

            ;; -- accent layer (Ergo-L ★ latch replacement) --
            ${readPart accentFile}

            ;; -- alternative layers + ` switcher (qwerty / gaming / basic) --
            ${readPart switcherFile}

            ;; -- layout aliases (Ergo-L PC) --
            ${readPart layoutAliasFile}

            ;; -- accent composition aliases (Ergo-L) --
            ${readPart accentAliasFile}

            ;; Application launcher shortcut for navigation layer ([Space]+[P])
            (defalias run XX)
          '';
        };
    };
  };
}
