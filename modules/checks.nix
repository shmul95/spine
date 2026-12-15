{ self, ... }: {
  perSystem = { pkgs, ... }:
    let
      lib = pkgs.lib;
      mkHm = extra: self.inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          self.homeManagerModules.default
          {
            home.username = "spine-check";
            home.homeDirectory = "/home/spine-check";
            home.stateVersion = "25.05";
          }
          extra
        ];
      };
      hm = mkHm { };
      names = map (p: p.name) hm.config.home.packages;
      dupes = builtins.filter
        (n: builtins.length (builtins.filter (m: m == n) names) > 1)
        (lib.unique names);

      # CI-02 / CASC-02: cascade regression test. This file is the only place
      # in spine that names both shmulvim and djinn (CASC-03 sanctioned fixture).
      off = mkHm {
        programs.shmulvim.enable = false;
        programs.djinn.enable = true;
      };
      offExtra = off.config.programs.shmulvim.extraConfig;
      offNames = map (p: p.name) off.config.home.packages;
      leaked = builtins.filter
        (n: builtins.match ".*(djinn|nvf).*" n != null)
        offNames;
      onExtra = hm.config.programs.shmulvim.extraConfig;
      failures =
        lib.optional (offExtra != "")
          "shmulvim off: extraConfig not empty (djinn content leaked)"
        ++ lib.optional (leaked != [ ])
          "shmulvim off: home.packages still has: ${lib.concatStringsSep ", " leaked}"
        ++ lib.optional (!(lib.hasInfix ''require("djinn")'' onExtra))
          ''defaults: extraConfig lacks require("djinn") (positive control failed)''
        ++ lib.optional (hm.config.programs.djinn.api_key_file != null)
          "defaults: programs.djinn.api_key_file must stay null in spine; hosts set credential paths (SEC-02)"
        ++ lib.optional (off.config.programs.djinn.api_key_file != null)
          "shmulvim off: programs.djinn.api_key_file must stay null in spine (SEC-02)";
    in {
      checks.suite-package-names = pkgs.runCommand "spine-suite-package-names" { } ''
        ${lib.optionalString (dupes != []) ''
          echo "duplicate home.packages names: ${lib.concatStringsSep ", " dupes}" >&2
          exit 1
        ''}
        echo "ok: ${toString (builtins.length names)} packages, no duplicate names" > $out
      '';

      checks.cascade = pkgs.runCommand "spine-cascade" { } ''
        ${lib.optionalString (failures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" failures)} >&2
          exit 1
        ''}
        echo "ok: shmulvim off => djinn inactive; defaults => djinn active; no credential path set (SEC-02)" > $out
      '';
    };
}
