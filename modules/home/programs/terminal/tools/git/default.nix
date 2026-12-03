{
  lib,
  config,
  namespace,
  ...
}:

let
  inherit (lib) types mkEnableOption mkIf;
  inherit (lib.${namespace}) mkOpt enabled;
  inherit (config.${namespace}) user;
  inherit (config.${namespace}.programs.terminal.shells) fish;

  cfg = config.${namespace}.programs.terminal.tools.git;
in
{
  options.${namespace}.programs.terminal.tools.git = {
    enable = mkEnableOption "Whether or not to enable git.";
    user.name = mkOpt types.str user.gitUsername "The name to configure git with.";
    user.email = mkOpt types.str user.gitEmail "The email to configure git with.";
    # FIXME: setup ssh keys
    signingKey = mkOpt types.str "" "The key ID to sign commits with.";
    signByDefault = mkOpt types.bool false "Whether to sign commits by default.";
  };

  config = mkIf cfg.enable {
    programs = {
      git = {
        enable = true;
        lfs = enabled;

        signing = {
          key = cfg.signingKey;
          inherit (cfg) signByDefault;
        };

        settings = {
          inherit (cfg) user;
          # A config-based hook, not core.hooksPath: that one hides each repo's
          # own .git/hooks and makes pre-commit/prek refuse to install.
          hook.nocommit = {
            event = "pre-commit";
            command = "${./pre-commit-nocommit.sh}";
          };
          init = {
            defaultBranch = "main";
          };
          pull = {
            rebase = true;
          };
          push = {
            autoSetupRemote = true;
          };
          core = {
            whitespace = "trailing-space,space-before-tab";
          };
          safe = {
            directory = "${user.home}/.config.${namespace}";
          };
        };
      };

      gh = {
        enable = true;
        gitCredentialHelper.enable = true;
        settings.version = 1;
      };

      fish = mkIf fish.enable {
        shellAbbrs = {
          g = "git";
          ga = "git add";
          "ga." = "git add .";
          gamend = "git commit --amend --no-edit";
          gb = "git branch";
          gc = "git commit";
          gcl = "git clone";
          gl = ''git log --graph --pretty="format:%C(yellow)%h%Creset %C(red)%G?%Creset%C(green)%d%Creset %s %Cblue(%cr) %C(bold blue)<%aN>%Creset"'';
          gco = "git checkout";
          gd = "git diff";
          gdt = "git difftool";
          gds = "git diff --staged";
          gp = "git push";
          gpf = "git push --force-with-lease";
          gf = "git fetch";
          gF = "git pull";
          grc = "git rebase --continue";
          gri = "git rebase --interactive";
          gra = "git rebase --abort";
          grs = "git rebase --skip";
          gs = "git status --short";
          gS = "git status";
          gst = "git stash";
          gstl = "git stash list";
          gstp = "git stash pop";
        };
      };
    };
  };
}
