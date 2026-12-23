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
      off = (mkHm { }).config;
      on = (mkHm { programs.hyprmux.enable = true; }).config;
      onNoVigil = (mkHm { programs.hyprmux.enable = true; programs.tshmux.vigil.enable = false; }).config;
      names = c: map (p: p.name) c.home.packages;
      dupes = c: builtins.filter (n: builtins.length (builtins.filter (m: m == n) (names c)) > 1) (lib.unique (names c));
      failures =
        # opt-in: the suite default stays tshmux + shmulvim
        lib.optional off.programs.hyprmux.enable "defaults: hyprmux must stay disabled"
        ++ lib.optional (!off.programs.tshmux.enable) "defaults: tshmux must stay enabled"
        ++ lib.optional (!off.programs.shmulvim.installPackage) "defaults: shmulvim must keep installing nvim"
        # enabled: hyprmux takes over, the old modules stop installing
        ++ lib.optional on.programs.tshmux.enable "hyprmux on: tshmux must be disabled"
        ++ lib.optional on.programs.shmulvim.installPackage "hyprmux on: shmulvim must not install nvim"
        ++ lib.optional (!on.programs.hyprmux.nvim.installPackage) "hyprmux on: hyprmux must install nvim"
        ++ lib.optional (on.programs.hyprmux.tmux.status.position != on.programs.tshmux.status.position)
          "hyprmux on: tmux options not mirrored from programs.tshmux"
        # vigil survives tshmux being off, and follows its own switch
        ++ lib.optional (!on.programs."vigil-tmux".enable) "hyprmux on: vigil-tmux must stay enabled"
        ++ lib.optional onNoVigil.programs."vigil-tmux".enable "hyprmux on + tshmux.vigil off: vigil-tmux must be off"
        ++ lib.optional (dupes on != [ ]) "hyprmux on: duplicate home.packages names: ${lib.concatStringsSep ", " (dupes on)}";
    in {
      checks.hyprmux = pkgs.runCommand "spine-hyprmux" { } ''
        ${lib.optionalString (failures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" failures)} >&2
          exit 1
        ''}
        # vigil's run-shell in the generated ~/.tmux.conf: present when on, absent when off
        grep -q tmuxplugin-vigil ${on.home.file.".tmux.conf".source} \
          || { echo "hyprmux on: vigil run-shell missing from ~/.tmux.conf" >&2; exit 1; }
        if grep -q tmuxplugin-vigil ${onNoVigil.home.file.".tmux.conf".source}; then
          echo "hyprmux on + vigil off: vigil line still in ~/.tmux.conf" >&2; exit 1
        fi
        echo "ok: hyprmux opt-in; when on it replaces tshmux/shmulvim installs, mirrors options, keeps vigil" > $out
      '';
    };
}
