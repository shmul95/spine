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
      # HM wraps the final config so that failed assertions throw. To read the
      # assertions themselves, evaluate the composer module alone (with stubs for
      # the two HM options it touches) using HM's extended lib.
      extLib = import (self.inputs.home-manager + "/modules/lib/stdlib-extended.nix") lib;
      mk = extra: extLib.evalModules {
        specialArgs = { inherit pkgs; };
        modules = [
          {
            options.assertions = lib.mkOption { type = lib.types.listOf lib.types.raw; default = [ ]; };
            options.home.activation = lib.mkOption { type = lib.types.attrsOf lib.types.raw; default = { }; };
          }
          self.spine.homeModules.settings-composer
          { programs.agentConfig.enable = true; }
          extra
        ];
      };
      # full Home Manager integration (positive control; a duplicate must throw there)
      mkEnabled = extra: mkHm { imports = [ { programs.agentConfig.enable = true; } extra ]; };
      forced = cfg: builtins.tryEval (builtins.deepSeq cfg.config.programs.agentConfig.rendered true);
      integrationOk = (forced (mkEnabled { programs.agentConfig.settings.packA.env.X = "1"; })).success;
      integrationDupThrows = !(forced (mkEnabled {
        programs.agentConfig.settings = {
          packA.statusLine.command = "a";
          packB.statusLine.command = "b";
        };
      })).success;

      rendered = cfg: cfg.config.programs.agentConfig.rendered;
      failedAssertions = cfg:
        map (a: a.message) (builtins.filter (a: !a.assertion) cfg.config.assertions);
      has = sub: s: lib.hasInfix sub s;

      # 1. disjoint keys merge
      disjoint = mk {
        programs.agentConfig.settings = {
          packA.statusLine = { type = "command"; command = "a"; };
          packB.env.X = "1";
        };
      };
      # 2. duplicate top-level key
      dup = mk {
        programs.agentConfig.settings = {
          packA.statusLine.command = "a";
          packB.statusLine.command = "b";
        };
      };
      dupMsgs = failedAssertions dup;
      # 3. mergeKeys
      mkeys = mk {
        programs.agentConfig.mergeKeys = [ "hooks" ];
        programs.agentConfig.settings = {
          packA.hooks.PreToolUse = [ 1 ];
          packB.hooks = { PreToolUse = [ 2 ]; Stop = [ 3 ]; };
        };
      };
      # 4. user overrides win
      uo = mk {
        programs.agentConfig.settings.packA.statusLine = { type = "command"; command = "a"; };
        programs.agentConfig.userOverrides.statusLine.command = "u";
      };
      uoDup = mk {
        programs.agentConfig.settings = {
          packA.statusLine.command = "a";
          packB.statusLine.command = "b";
        };
        programs.agentConfig.userOverrides.statusLine.command = "u";
      };
      # 5. order independence
      ordA = mk {
        programs.agentConfig.mergeKeys = [ "hooks" ];
        programs.agentConfig.settings = {
          packA = { hooks.Stop = [ "a" ]; env.A = "1"; };
          packB = { hooks.Stop = [ "b" ]; env.B = "2"; };
        };
      };
      ordB = mk {
        programs.agentConfig.mergeKeys = [ "hooks" ];
        programs.agentConfig.settings = {
          packB = { env.B = "2"; hooks.Stop = [ "b" ]; };
          packA = { env.A = "1"; hooks.Stop = [ "a" ]; };
        };
      };
      # 6. empty / disabled
      empty = mk { programs.agentConfig.userOverrides.a = 1; };
      emptyNoUo = mk { };
      disabled = mkHm { };
      # 7. defaults
      defaults = mkHm { };

      failures =
        lib.optional (!integrationOk) "integration: enabled HM config with one fragment must evaluate"
        ++ lib.optional (!integrationDupThrows)
          "integration: duplicate key must fail the real Home Manager evaluation"
        ++ lib.optional (rendered disjoint != {
          statusLine = { type = "command"; command = "a"; };
          env.X = "1";
        }) "disjoint: fragments not merged (${builtins.toJSON (rendered disjoint)})"
        ++ lib.optional (failedAssertions disjoint != [ ])
          "disjoint: unexpected assertion"
        ++ lib.optional (builtins.length dupMsgs != 1)
          "duplicate: expected exactly one failed assertion, got ${toString (builtins.length dupMsgs)}"
        ++ lib.optional (dupMsgs != [ ] && !(has "statusLine" (builtins.head dupMsgs)
          && has "packA" (builtins.head dupMsgs) && has "packB" (builtins.head dupMsgs)))
          "duplicate: message must name statusLine, packA and packB"
        ++ lib.optional ((rendered mkeys).hooks != { PreToolUse = [ 1 2 ]; Stop = [ 3 ]; })
          "mergeKeys: hooks not deep-merged/concatenated (${builtins.toJSON (rendered mkeys)})"
        ++ lib.optional (failedAssertions mkeys != [ ])
          "mergeKeys: unexpected assertion"
        ++ lib.optional ((rendered uo).statusLine != { type = "command"; command = "u"; })
          "userOverrides: did not win (${builtins.toJSON (rendered uo)})"
        ++ lib.optional (builtins.length (failedAssertions uoDup) != 1)
          "userOverrides: must not add assertions beyond the duplicate one"
        ++ lib.optional (builtins.toJSON (rendered ordA) != builtins.toJSON (rendered ordB))
          "order: rendered output depends on attribute definition order"
        ++ lib.optional ((rendered ordA).hooks.Stop != [ "a" "b" ])
          "order: lists must concatenate in fragment-name order"
        ++ lib.optional (rendered empty != { a = 1; }) "empty: expected only userOverrides"
        ++ lib.optional (rendered emptyNoUo != { }) "empty: expected {}"
        ++ lib.optional (rendered disabled != null) "disabled: rendered must be null"
        ++ lib.optional (defaults.config.programs.agentConfig.enable != false)
          "defaults: enable must be false"
        ++ lib.optional (defaults.config.programs.agentConfig.mergeKeys != [ ])
          "defaults: mergeKeys must be []"
        ++ lib.optional (defaults.config.programs.agentConfig.configDir != ".claude")
          "defaults: configDir must be .claude";
    in {
      checks.settings-composer = pkgs.runCommand "spine-settings-composer" { } ''
        ${lib.optionalString (failures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" failures)} >&2
          exit 1
        ''}
        echo "ok: settings composer merge, mergeKeys, duplicate assertion, override and order checks pass" > $out
      '';
    };
}
