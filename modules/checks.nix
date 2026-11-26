{ self, ... }: {
  perSystem = { pkgs, ... }:
    let
      hm = self.inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          self.homeManagerModules.default
          {
            home.username = "spine-check";
            home.homeDirectory = "/home/spine-check";
            home.stateVersion = "25.05";
          }
        ];
      };
      names = map (p: p.name) hm.config.home.packages;
      dupes = builtins.filter
        (n: builtins.length (builtins.filter (m: m == n) names) > 1)
        (pkgs.lib.unique names);
    in {
      checks.suite-package-names = pkgs.runCommand "spine-suite-package-names" { } ''
        ${pkgs.lib.optionalString (dupes != []) ''
          echo "duplicate home.packages names: ${pkgs.lib.concatStringsSep ", " dupes}" >&2
          exit 1
        ''}
        echo "ok: ${toString (builtins.length names)} packages, no duplicate names" > $out
      '';
    };
}
