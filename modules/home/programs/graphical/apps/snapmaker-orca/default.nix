{
  config,
  lib,
  namespace,
  pkgs,
  ...
}:

let
  inherit (lib.${namespace}) mkBoolOpt;

  cfg = config.${namespace}.programs.graphical.apps.snapmaker-orca;
in
{
  options.${namespace}.programs.graphical.apps.snapmaker-orca = {
    enable = mkBoolOpt false "Whether or not to install Snapmaker Orca, the Snapmaker fork of OrcaSlicer.";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.${namespace}.snapmaker-orca ];
  };
}
