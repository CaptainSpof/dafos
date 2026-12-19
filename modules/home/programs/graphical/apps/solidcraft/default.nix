{
  config,
  lib,
  namespace,
  pkgs,
  ...
}:

let
  inherit (lib.${namespace}) mkBoolOpt;

  cfg = config.${namespace}.programs.graphical.apps.solidcraft;
in
{
  options.${namespace}.programs.graphical.apps.solidcraft = {
    enable = mkBoolOpt false "Whether or not to install SolidCraft, a parametric CAD app (also an MCP server for Claude).";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.${namespace}.solidcraft ];
  };
}
