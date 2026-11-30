{
  config,
  inputs,
  lib,
  namespace,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf;
  inherit (lib.${namespace}) mkBoolOpt mkOpt;

  dmsShell = lib.${namespace}.mkDmsShell pkgs inputs;

  matugenConfigDir = "${config.xdg.configHome}/matugen";

  # Qt palette file our qt6ct.conf (style=Darkly) points its color_scheme_path
  # at, rendered from the template below.
  targetOutputPath = "${config.xdg.configHome}/qt6ct/colors/matugen.conf";

  # Qt/KDE colour-scheme template bodies, and the reasoning behind the palette
  # they pick, live in ./colors.nix.
  schemes = import ./colors.nix { inherit lib; };

  qtctTemplatePath = "${matugenConfigDir}/templates/qtct-colors.conf";

  # KDE colour scheme: one auto file (whatever mode is current) plus the forced
  # Light/Dark pair plasma-manager pins a session to by name.
  kdeSchemeTemplatePath = mode: "${matugenConfigDir}/templates/kde-colors-${mode}.colors";
  kdeSchemeOutPath = name: "${config.xdg.dataHome}/color-schemes/${name}.colors";

  # GTK matugen template and its rendered outputs. matugen writes
  # ~/.config/gtk-{3,4}.0/gtk.css on each theme change so GTK/libadwaita apps
  # follow the wallpaper under niri. (wezterm is handled by DMS's own built-in
  # template; GTK and the Qt/KDE schemes are hand-rolled here.)
  gtkTemplatePath = "${matugenConfigDir}/templates/gtk-colors.css";
  gtk3CssPath = "${config.xdg.configHome}/gtk-3.0/gtk.css";
  gtk4CssPath = "${config.xdg.configHome}/gtk-4.0/gtk.css";

  niriRingsTemplatePath = "${matugenConfigDir}/templates/niri-rings.kdl";
  niriRingsOutPath = "${config.xdg.configHome}/niri/dms/dafos-rings.kdl";

  qt6ctConfPath = "${config.xdg.configHome}/qt6ct/qt6ct.conf";
  qt6ctConf = pkgs.writeText "qt6ct.conf" ''
    [Appearance]
    style=Darkly
    custom_palette=true
    color_scheme_path=${targetOutputPath}
    icon_theme=Papirus-Dark
  '';

  cfg = config.${namespace}.desktop.dms;

  # dms embeds its Quickshell runtime (dux-qt-base) and wraps itself with a
  # fixed QML import path, so the Home Assistant plugin's `import QtWebSockets`
  # needs the module added through the package's extraQtPackages.
  dmsShellWithWebSockets = dmsShell.override {
    extraQtPackages = [ pkgs.kdePackages.qtwebsockets ];
  };

  # The bar/dock building blocks hosts compose from; see ./bar.nix. Published
  # as `bar.parts` below so a host can reach them without importing a path out
  # of this module.
  barParts = import ./bar.nix;

  # User location (lat/long/name), reused to fix the DMS weather widget's
  # location instead of DMS's IP-based auto location.
  userLocation = config.${namespace}.user.location;

  # Settings that have to be *enforced*, not merely seeded: settings.json is
  # written from Nix once and owned by DMS afterwards, so anything added to
  # dmsSettings alone never reaches an install that already exists — and a DMS
  # schema migration can silently reset one of these. The dmsEnforcedSettings
  # activation below patches exactly these keys back on every switch.
  #
  # - matugenTemplate*: DMS's built-in templates for the files this module
  #   renders itself. Both sides writing the same target is the failure mode to
  #   avoid (qt6ct and wezterm collided once).
  # - calendarBackend: the dash's calendar card is fed by DankCalendar's dcal
  #   daemon over IPC. DMS's "auto" looks for khal, which is not configured, so
  #   a reset here quietly empties the card.
  enforcedSettings = {
    matugenTemplateGtk = false;
    matugenTemplateQt6ct = false;
    matugenTemplateKcolorscheme = false;
    calendarBackend = "dankcal";
  };

  dmsSettings = lib.recursiveUpdate (lib.importJSON ./settings.json) (
    enforcedSettings
    // {
      barConfigs = cfg.bar.configs;
      controlCenterWidgets = cfg.bar.controlCenterWidgets;
      dockConfigs = cfg.bar.dockConfigs;

      # Everything below is an intentional delta from DMS's own defaults. The
      # bulk of the baseline lives in ./settings.json (extracted from a running
      # install, which persists only non-default values); these are the ones
      # dafos has a reason to hold, so they are stated here with that reason.

      # Clock & locale. "24h" rather than DMS's "auto", which follows the
      # locale — same result today, but not a thing to leave to chance.
      clockFormat = "24h";
      clockDateFormat = "dddd d MMMM";

      # (calendarBackend is not here — it is in `enforcedSettings` above,
      # because seeding it once was not enough to keep it.)

      # Theming. `runUserMatugenTemplates` and `syncModeWithPortal` match DMS's
      # defaults but are load-bearing: the first renders the templates in this
      # module, the second is the light/dark chain described in AGENTS.md.
      currentThemeName = "dynamic";
      currentThemeCategory = "dynamic";
      matugenScheme = "scheme-fruit-salad";
      matugenSourceMode = "value";
      runUserMatugenTemplates = true;
      syncModeWithPortal = true;
      terminalsAlwaysDark = true;

      # Weather location is driven from dafos.user.location by the dmsWeather
      # activation below, so DMS's IP lookup stays off.
      useAutoLocation = false;

      networkPreference = "ethernet";
      # (launcherLogoMode moved into the launcherButton widget — see bar.nix.)
    }
  );

  dmsSettingsSeed = (pkgs.formats.json { }).generate "dms-settings-seed.json" dmsSettings;
  dmsSettingsPath = "${config.xdg.configHome}/DankMaterialShell/settings.json";

  # DMS session state (dock pinned apps, wallpaper, night mode, …) lives here.
  dmsSessionPath = "${config.xdg.stateHome}/DankMaterialShell/session.json";
in
{
  # The "Games" launcher folder (plugin + desktop-entry sync) lives on its own.
  imports = [
    (import ./games.nix { inherit namespace; })
    (import ./widget-positions.nix { inherit namespace; })
    (import ./sidebar.nix { inherit namespace; })
  ];

  options.${namespace}.desktop.dms = {
    enable = mkBoolOpt true "Whether or not to use dms";

    dockApps = mkOpt (with lib.types; listOf str) [
      "firefox-nightly"
      "emacs"
      "steam"
      "org.wezfurlong.wezterm"
      "org.kde.dolphin"
    ] "App IDs (desktop-entry basenames) pinned to the DMS dock, in order. Override per host.";

    hiddenTrayIds = mkOpt (with lib.types; nullOr (listOf str)) null ''
      System-tray item ids hidden in the DMS bar; every other icon stays visible.
      Replaces the list on each switch. null leaves it to DMS.
    '';

    # Bars and dock. The defaults here are the generic ones — a host that wants
    # a bar on a particular panel assembles `configs` itself from `parts`, in
    # its own homes/daf@<host>/default.nix. See ./bar.nix.
    bar = {
      parts =
        mkOpt lib.types.attrs barParts
          "Bar/dock building blocks hosts compose from: `mainBar` and `sideBar` (bars), `islandStyle` (a style merged over a bar), `controlCenterWidgets` and `dockConfigs` (lists). Read this to build `configs`; replace an entry to change that piece fleet-wide.";

      configs =
        mkOpt (with lib.types; listOf attrs) [ cfg.bar.parts.mainBar ]
          "DMS bar layout (barConfigs), in Nix. Defaults to the main bar alone; hosts add their own bars from `parts`.";
      controlCenterWidgets = mkOpt (
        with lib.types; listOf attrs
      ) cfg.bar.parts.controlCenterWidgets "DMS control-center quick-settings tiles.";
      dockConfigs =
        mkOpt (with lib.types; listOf attrs) cfg.bar.parts.dockConfigs
          "DMS dock layout (dockConfigs). Pinned apps are separate — see `dockApps`.";
    };
  };

  config = mkIf cfg.enable {

    # Qt palette (qt6ct) and KDE colour schemes, matugen-rendered — DMS's own
    # qt6ct/kcolorscheme templates are switched off in favour of these (see
    # enforcedSettings). ./colors.nix holds the bodies, and the reason
    # selection and hover pick the roles they do.
    xdg.configFile."matugen/templates/qtct-colors.conf".text = schemes.qtctColors "default";
    xdg.configFile."matugen/templates/kde-colors-default.colors".text =
      schemes.kdeColorScheme "default";
    xdg.configFile."matugen/templates/kde-colors-light.colors".text = schemes.kdeColorScheme "light";
    xdg.configFile."matugen/templates/kde-colors-dark.colors".text = schemes.kdeColorScheme "dark";

    # GTK colours, matugen-rendered. libadwaita reads ~/.config/gtk-4.0/gtk.css
    # directly; adw-gtk3 picks the same @define-color names up for GTK3. matugen
    # overwrites these on each theme change (DMS triggers it under niri).
    xdg.configFile."matugen/templates/gtk-colors.css".text = ''
      /* Generated by matugen — dynamic GTK colours (niri/DMS). */
      @define-color accent_color {{colors.primary.default.hex}};
      @define-color accent_bg_color {{colors.primary.default.hex}};
      @define-color accent_fg_color {{colors.on_primary.default.hex}};

      @define-color window_bg_color {{colors.surface.default.hex}};
      @define-color window_fg_color {{colors.on_surface.default.hex}};

      @define-color view_bg_color {{colors.surface.default.hex}};
      @define-color view_fg_color {{colors.on_surface.default.hex}};

      @define-color headerbar_bg_color {{colors.surface_container.default.hex}};
      @define-color headerbar_fg_color {{colors.on_surface.default.hex}};
      @define-color headerbar_border_color {{colors.on_surface.default.hex}};
      @define-color headerbar_backdrop_color {{colors.surface.default.hex}};
      @define-color headerbar_shade_color {{colors.shadow.default.hex}};

      @define-color card_bg_color {{colors.surface_container.default.hex}};
      @define-color card_fg_color {{colors.on_surface.default.hex}};
      @define-color card_shade_color {{colors.shadow.default.hex}};

      @define-color dialog_bg_color {{colors.surface_container_high.default.hex}};
      @define-color dialog_fg_color {{colors.on_surface.default.hex}};

      @define-color popover_bg_color {{colors.surface_container.default.hex}};
      @define-color popover_fg_color {{colors.on_surface.default.hex}};

      @define-color sidebar_bg_color {{colors.surface_container.default.hex}};
      @define-color sidebar_fg_color {{colors.on_surface.default.hex}};
      @define-color sidebar_backdrop_color {{colors.surface.default.hex}};
      @define-color sidebar_border_color {{colors.outline_variant.default.hex}};
      @define-color sidebar_shade_color {{colors.shadow.default.hex}};

      @define-color secondary_sidebar_bg_color {{colors.surface_container_low.default.hex}};
      @define-color secondary_sidebar_fg_color {{colors.on_surface.default.hex}};

      @define-color destructive_color {{colors.error.default.hex}};
      @define-color destructive_bg_color {{colors.error.default.hex}};
      @define-color destructive_fg_color {{colors.on_error.default.hex}};

      @define-color success_color {{colors.tertiary.default.hex}};
      @define-color success_bg_color {{colors.tertiary.default.hex}};
      @define-color success_fg_color {{colors.on_tertiary.default.hex}};

      @define-color warning_color {{colors.secondary.default.hex}};
      @define-color warning_bg_color {{colors.secondary.default.hex}};
      @define-color warning_fg_color {{colors.on_secondary.default.hex}};

      @define-color error_color {{colors.error.default.hex}};
      @define-color error_bg_color {{colors.error.default.hex}};
      @define-color error_fg_color {{colors.on_error.default.hex}};

      @define-color borders {{colors.outline_variant.default.hex}};
    '';

    xdg.configFile."matugen/templates/niri-rings.kdl".text = ''
      // Generated by matugen — dynamic niri ring colours (see dms/default.nix).
      layout {
          focus-ring {
              width 2
              active-gradient from="{{colors.primary.default.hex}}" to="{{colors.inverse_primary.default.hex}}" angle=45 in="oklch shorter hue"
              inactive-color "transparent"
          }

          border {
              width 1
              active-color   "{{colors.surface_container_lowest.default.hex}}"
              inactive-color "{{colors.surface_container_lowest.default.hex}}"
          }
      }
    '';

    xdg.configFile."matugen/config.toml".text = lib.mkForce ''
      [config]
      # General Matugen settings can go here
      # (wezterm is handled by DMS's own built-in template; everything below is
      # ours, and the DMS templates writing the same files are switched off in
      # settings.json — see enforcedSettings.)

      [templates.qt6ct]
      input_path = "${qtctTemplatePath}"
      output_path = "${targetOutputPath}"

      [templates.kde-colors]
      input_path = "${kdeSchemeTemplatePath "default"}"
      output_path = "${kdeSchemeOutPath "DankMatugen"}"

      [templates.kde-colors-light]
      input_path = "${kdeSchemeTemplatePath "light"}"
      output_path = "${kdeSchemeOutPath "DankMatugenLight"}"

      [templates.kde-colors-dark]
      input_path = "${kdeSchemeTemplatePath "dark"}"
      output_path = "${kdeSchemeOutPath "DankMatugenDark"}"

      [templates.gtk3]
      input_path = "${gtkTemplatePath}"
      output_path = "${gtk3CssPath}"

      [templates.gtk4]
      input_path = "${gtkTemplatePath}"
      output_path = "${gtk4CssPath}"

      [templates.niri-rings]
      input_path = "${niriRingsTemplatePath}"
      output_path = "${niriRingsOutPath}"
    '';

    systemd.user.services.dms.Service.ExecCondition = ''
      ${lib.getExe pkgs.bash} -c '[[ ":$XDG_CURRENT_DESKTOP:" == *:niri:* ]]'
    '';

    # Stop DMS from re-imposing its own display layout over the Nix-pinned niri
    # outputs
    xdg.configFile."DankMaterialShell/monitors.json".text = builtins.toJSON {
      version = 1;
      configurations = [ ];
    };

    # Seed DMS's settings.json from Nix once, then let DMS own it at runtime so
    # GUI changes persist across reboots — specifically desktop-widget positions,
    # which DMS only stores here (no separate state file) and rewrites on drag.
    #
    # We deliberately do NOT use programs.dank-material-shell.settings: that
    # writes a read-only store symlink, so every DMS write fails with EACCES and
    # the layout reverts to the snapshot on each restart. Instead ./settings.json
    # (+ the dmsSettings scalars) is a *baseline* copied into a writable file on
    # first activation only.
    #
    # The guard seeds when the target is missing or still the old store symlink;
    # once it's a plain writable file, DMS owns it and activation leaves it alone
    # (home-manager's cleanup only removes paths that still link into the store,
    # so the writable copy is never reaped). To re-baseline from Nix after
    # editing ./settings.json, delete the file and re-activate:
    #   rm ~/.config/DankMaterialShell/settings.json && home-manager switch
    home.activation.seedDmsSettings = config.lib.dag.entryAfter [ "writeBoundary" ] ''
      if [ ! -e "${dmsSettingsPath}" ] || [ -L "${dmsSettingsPath}" ]; then
        run rm -f ${lib.escapeShellArg dmsSettingsPath}
        run mkdir -p "$(dirname ${lib.escapeShellArg dmsSettingsPath})"
        run install -m 0644 ${dmsSettingsSeed} ${lib.escapeShellArg dmsSettingsPath}
      fi
    '';

    # …with one exception to "seeded once": `enforcedSettings` (see the let
    # binding for what is in it and why each key is there). A settings.json
    # seeded before one of those keys existed — or a DMS schema migration that
    # resets it — leaves the install quietly wrong, so patch just those keys,
    # the way dmsDockApps patches pinnedApps. A running DMS holds settings in
    # memory, hence the restart.
    home.activation.dmsEnforcedSettings = config.lib.dag.entryAfter [ "seedDmsSettings" ] ''
      settings=${lib.escapeShellArg dmsSettingsPath}
      want=${lib.escapeShellArg (builtins.toJSON enforcedSettings)}
      if [ -f "$settings" ] && ! ${pkgs.jq}/bin/jq -e --argjson want "$want" \
        'contains($want)' "$settings" >/dev/null; then
        tmp=$(mktemp)
        ${pkgs.jq}/bin/jq --argjson want "$want" '. * $want' "$settings" > "$tmp" \
          && run mv "$tmp" "$settings"
        ${pkgs.systemd}/bin/systemctl --user restart dms.service 2>/dev/null || true
      fi
    '';

    # qt6ct.conf: Nix-owned, written unconditionally each activation (the style /
    # icon theme are fully declarative). Must be a writable copy, not a store
    # symlink — DMS touches it (refreshQt6ct) on each theme change and qt6ct
    # rewrites it on reload. The matugen palette it points at (color_scheme_path)
    # is regenerated by DMS's built-in qt6ct template at runtime.
    home.activation.seedQt6ctConf = config.lib.dag.entryAfter [ "writeBoundary" ] ''
      run rm -f ${lib.escapeShellArg qt6ctConfPath}
      run install -Dm0644 ${qt6ctConf} ${lib.escapeShellArg qt6ctConfPath}
    '';

    # Keep the DMS dock's pinned apps (session.json `dockPins.dock`) declarative and
    # host-overridable via the `dockApps` option above. session.json is otherwise
    # DMS-owned runtime state (DMS rewrites it on launcher use, wallpaper change,
    # …), so we can't symlink it — we patch just the one key with jq, preserving
    # everything else, and only when it actually differs. A running DMS holds the
    # session in memory and would clobber our write on its next save, so restart
    # it when the value changes (best-effort; at boot DMS just reads the file).
    home.activation.dmsDockApps = config.lib.dag.entryAfter [ "writeBoundary" ] ''
      session=${lib.escapeShellArg dmsSessionPath}
      desired=${lib.escapeShellArg (builtins.toJSON cfg.dockApps)}
      run mkdir -p "$(dirname "$session")"
      if [ -f "$session" ]; then
        current=$(${pkgs.jq}/bin/jq -c '.dockPins.dock // null' "$session")
      else
        current=missing
        run sh -c "echo '{}' > $session"
      fi
      if [ "$current" != "$(printf '%s' "$desired" | ${pkgs.jq}/bin/jq -c .)" ]; then
        tmp=$(mktemp)
        ${pkgs.jq}/bin/jq --argjson apps "$desired" '.dockPins.dock = $apps' "$session" > "$tmp" \
          && run mv "$tmp" "$session"
        ${pkgs.systemd}/bin/systemctl --user restart dms.service 2>/dev/null || true
      fi
    '';

    # Hidden tray icons (session.json `hiddenTrayIds`), patched like dmsDockApps,
    # which has already created the file by the time this runs.
    home.activation.dmsHiddenTrayIds = mkIf (cfg.hiddenTrayIds != null) (
      config.lib.dag.entryAfter [ "dmsDockApps" ] ''
        session=${lib.escapeShellArg dmsSessionPath}
        ids=${lib.escapeShellArg (builtins.toJSON cfg.hiddenTrayIds)}
        if [ -f "$session" ] && ! ${pkgs.jq}/bin/jq -e --argjson ids "$ids" \
          '.hiddenTrayIds == $ids' "$session" >/dev/null; then
          tmp=$(mktemp)
          ${pkgs.jq}/bin/jq --argjson ids "$ids" '.hiddenTrayIds = $ids' "$session" > "$tmp" \
            && run mv "$tmp" "$session"
          ${pkgs.systemd}/bin/systemctl --user restart dms.service 2>/dev/null || true
        fi
      ''
    );

    # Weather location: drive DMS's weather off dafos.user.location rather than
    # its IP-based auto location.
    home.activation.dmsWeather = config.lib.dag.entryAfter [ "writeBoundary" ] ''
      session=${lib.escapeShellArg dmsSessionPath}
      coords=${lib.escapeShellArg "${userLocation.latitude},${userLocation.longitude}"}
      name=${lib.escapeShellArg userLocation.name}
      run mkdir -p "$(dirname "$session")"
      [ -f "$session" ] || run sh -c "echo '{}' > $session"
      cur_coords=$(${pkgs.jq}/bin/jq -r '.weatherCoordinates // ""' "$session")
      cur_name=$(${pkgs.jq}/bin/jq -r '.weatherLocation // ""' "$session")
      if [ "$cur_coords" != "$coords" ] || [ "$cur_name" != "$name" ]; then
        tmp=$(mktemp)
        ${pkgs.jq}/bin/jq --arg c "$coords" --arg n "$name" \
          '.weatherCoordinates = $c | .weatherLocation = $n' "$session" > "$tmp" \
          && run mv "$tmp" "$session"
        ${pkgs.systemd}/bin/systemctl --user restart dms.service 2>/dev/null || true
      fi
    '';

    programs.dank-material-shell = {
      enable = true;

      # dms with the QtWebSockets QML module (see let binding) so the Home
      # Assistant plugin can `import QtWebSockets`.
      package = dmsShellWithWebSockets;

      # Plugin sources, pinned in ./plugins.nix (symlinked into the plugins dir).
      # Enable-state/settings stay in DMS's runtime-owned plugin_settings.json.
      plugins = import ./plugins.nix { inherit pkgs; };

      systemd = {
        enable = true; # Systemd service for auto-start
        restartIfChanged = true; # Auto-restart dms.service when dankMaterialShell changes
      };

      niri = {
        # Keybinds are defined directly in the niri module
        enableKeybinds = false;

        # Order matters: niri lets the *last* include win, and DMS's own
        # colors.kdl sets a flat active-color on both rings. "dafos-rings" is
        # the matugen-rendered override defined above (it lands in the same
        # niri/dms/ directory purely because that is the only path shape this
        # option can emit) and must therefore stay last in this list.
        includes.filesToInclude = [
          "alttab"
          "binds"
          "colors"
          "cursor"
          "layout"
          "windowrules"
          "wpblur"
          "dafos-rings"
        ];
      };

      # Core features
      enableSystemMonitoring = true; # System monitoring widgets (dgop)
      enableVPN = true; # VPN management widget
      enableDynamicTheming = true; # Wallpaper-based theming (matugen)
      enableAudioWavelength = true; # Audio visualizer (cava)
      # khal backend: off. The calendar card is fed by DankCalendar (dcal) via
      # calendarBackend = "dankcal" above; this option only installs khal, which
      # was never configured (no ~/.config/khal/config) and so always reported
      # itself unavailable.
      enableCalendarEvents = false;
    };
  };
}
