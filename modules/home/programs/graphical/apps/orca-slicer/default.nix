{
  config,
  lib,
  namespace,
  pkgs,
  ...
}:

let
  inherit (lib.${namespace}) mkBoolOpt;

  cfg = config.${namespace}.programs.graphical.apps.orca-slicer;
in
{
  options.${namespace}.programs.graphical.apps.orca-slicer = {
    enable = mkBoolOpt false "Whether or not to install OrcaSlicer, a 3D printing slicer.";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.orca-slicer ];
  };
}
