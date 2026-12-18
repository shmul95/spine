{ self, inputs, ... }: {
  perSystem = { pkgs, system, ... }:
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
        programs.shmulvim.djinn.enable = true;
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

      # Phase 4 (nixos class). The hermes-agent module is part of the FIXTURE only:
      # hermes-shmulsidian's nixosModule reads config.services.hermes-agent and the host
      # supplies hermes-agent's module. Spine itself never names that pairing.
      mkNixos = extra: inputs.nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          self.nixosModules.default
          inputs.hermes-shmulsidian.inputs.hermes-agent.nixosModules.default
          {
            boot.loader.grub.enable = false;
            fileSystems."/" = { device = "/dev/null"; fsType = "ext4"; };
            system.stateVersion = "26.05";
          }
          extra
        ];
      };
      nixosOff = (mkNixos { }).config;
      nixosOn = (mkNixos { services.hermes-agent.enable = true; }).config;
      nixosFailures =
        lib.optional nixosOff.services.hermes-agent.enable
          "nixos class: services.hermes-agent must stay disabled by default"
        ++ lib.optional (nixosOff.systemd.services ? shmulsidian-semantic)
          "nixos class: shmulsidian-semantic must not exist while hermes-agent is disabled"
        ++ lib.optional (!(nixosOn.systemd.services ? shmulsidian-semantic))
          "nixos class: shmulsidian-semantic missing when hermes-agent is enabled (positive control failed)";
    in {
      checks.nixos-class = pkgs.runCommand "spine-nixos-class" { } ''
        ${lib.optionalString (nixosFailures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" nixosFailures)} >&2
          exit 1
        ''}
        echo "ok: nixos class evaluates, inert by default, hermes-shmulsidian active when hermes-agent is enabled" > $out
      '';

      # SEC-02 audit scope: modules/*.nix except this file. Spine knows no secrets tooling.
      checks.no-secret-refs = pkgs.runCommand "spine-no-secret-refs" { } ''
        if grep -rEn 'agenix|age\.secrets|sops' --include='*.nix' --exclude=checks.nix ${./.}; then
          echo "spine production modules must not reference agenix/age.secrets/sops" >&2
          exit 1
        fi
        echo "ok: no secret tooling referenced in modules/*.nix" > $out
      '';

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
