{
  inputs,
  mkShell,
  pkgs,
  namespace,
  ...
}:

let
  # Not the `system` callPackage argument: it resolves to the deprecated
  # `pkgs.system` alias and warns.
  inherit (pkgs.stdenv.hostPlatform) system;
  pre-commit = inputs.self.checks.${system}.pre-commit-hooks;
in
mkShell {
  packages =
    with pkgs;
    [
      hydra-check
      nix-bisect
      nix-diff
      nix-health
      nix-index
      nix-inspect
      nix-melt
      nix-prefetch-git
      nix-search-cli
      nix-tree
      nil
      nixd
      nixpkgs-hammering
      nixpkgs-lint
    ]
    # Adds all the packages required for the pre-commit checks
    ++ pre-commit.enabledPackages;

  shellHook = ''
    ${pre-commit.shellHook}
    # Linked worktrees share this hook but only get a generated config once a
    # shell runs there: skip on a missing config instead of blocking commits.
    # Also installs the hook when the line above saw no config change.
    if common=$(git rev-parse --git-common-dir 2>/dev/null) &&
      ! grep -qs skip-on-missing-config "$common/hooks/pre-commit"; then
      prek install --allow-missing-config -c .pre-commit-config.yaml -t pre-commit
    fi
    echo 🔨 Welcome to ${namespace}


  '';
}
