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
      integrationOk = (forced (mkEnabled { programs.agentConfig.settings.packA.env.X = "1"; })).success
        && (builtins.tryEval (builtins.isString (mkEnabled { programs.agentConfig.settings.packA.env.X = "1"; }).config.home.activation.spineSettings.data)).success;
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

      # Audit gate: the composer files stay pack-agnostic and secret-tooling free.
      # The secret-tooling words are assembled from fragments so this file does not
      # itself trip checks.no-secret-refs.
      auditRegex = lib.concatStringsSep "|" [
        "gsd" "rea" "vigil" "shmulcode" "shmulsidian"
        ("ag" + "enix") ("so" + "ps") ("age" + "\\.secrets")
      ];
      auditFailures =
        lib.optional (defaults.config.programs.agentConfig.enable != false)
          "audit: programs.agentConfig.enable must stay false in the default module set";
    in {
      checks.settings-composer-audit = pkgs.runCommand "spine-settings-composer-audit" { } ''
        ${lib.optionalString (auditFailures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" auditFailures)} >&2
          exit 1
        ''}
        if grep -Eniw ${lib.escapeShellArg auditRegex} \
          ${./_settings-merge.nix} ${./_settings-install.nix} ${./settings-composer.nix}; then
          echo "composer files must name no pack and no secret tooling" >&2
          exit 1
        fi
        echo "ok: composer files are pack-agnostic; nothing enables programs.agentConfig by default" > $out
      '';

      checks.settings-composer =pkgs.runCommand "spine-settings-composer" { } ''
        ${lib.optionalString (failures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" failures)} >&2
          exit 1
        ''}
        echo "ok: settings composer merge, mergeKeys, duplicate assertion, override and order checks pass" > $out
      '';

      # SET-04: the installer run against a temp HOME inside the sandbox.
      checks.settings-composer-activation =
        let installer = import ./_settings-install.nix { inherit pkgs; };
        in pkgs.runCommand "spine-settings-composer-activation"
          { nativeBuildInputs = [ pkgs.jq pkgs.coreutils ]; } ''
          set -euo pipefail
          export HOME=$TMPDIR/home
          mkdir -p "$HOME"
          inst=${installer}/bin/spine-settings-install
          dir=$HOME/.claude
          t=$dir/settings.json
          h=$dir/.spine-settings.sha256
          fail() { echo "FAIL: $*" >&2; exit 1; }
          sum() { sha256sum "$1" | cut -d' ' -f1; }
          nbackups() { find "$dir" -maxdepth 1 -name 'settings.json.user-edit-*' | wc -l; }

          jq -n '{b: 2, a: {z: 1}}' > $TMPDIR/in1.json
          jq -n '{a: 9}' > $TMPDIR/in2.json
          jq -n '{c: 3}' > $TMPDIR/in3.json

          # 7 + 1: configDir missing is created; first write is a regular file
          [ ! -e "$dir" ] || fail "configDir should not exist yet"
          $inst $TMPDIR/in1.json "$dir"
          [ -f "$t" ] && [ ! -L "$t" ] || fail "settings.json is not a regular file"
          [ "$(jq -S -c . $TMPDIR/in1.json)" = "$(jq -S -c . "$t")" ] || fail "content differs"
          [ "$(cat "$h")" = "$(sum "$t")" ] || fail "hash file mismatch after first write"
          [ "$(nbackups)" = 0 ] || fail "unexpected backup on first write"

          # 2: idempotent rerun
          before=$(stat -c '%i %Y' "$t")
          sleep 1
          $inst $TMPDIR/in1.json "$dir"
          [ "$before" = "$(stat -c '%i %Y' "$t")" ] || fail "identical rerun rewrote the file"
          [ "$(nbackups)" = 0 ] || fail "backup on identical rerun"

          # 3: new input, file matches recorded hash -> replaced, no backup
          $inst $TMPDIR/in2.json "$dir"
          [ "$(jq -c . "$t")" = '{"a":9}' ] || fail "new content not installed"
          [ "$(cat "$h")" = "$(sum "$t")" ] || fail "hash not updated"
          [ "$(nbackups)" = 0 ] || fail "backup although file was unedited"

          # 4: user edit is backed up before overwrite
          jq '. + {handEdit: true}' "$t" > $TMPDIR/edited.json
          cp $TMPDIR/edited.json "$t"
          $inst $TMPDIR/in3.json "$dir"
          [ "$(nbackups)" = 1 ] || fail "expected exactly one backup, got $(nbackups)"
          grep -q handEdit "$dir"/settings.json.user-edit-* || fail "backup lacks the hand edit"
          [ "$(jq -c . "$t")" = '{"c":3}' ] || fail "new content not installed after edit"
          [ "$(cat "$h")" = "$(sum "$t")" ] || fail "hash not updated after edit"

          # 4b: two backups in the same second must not collide
          cp $TMPDIR/edited.json "$t"; $inst $TMPDIR/in1.json "$dir"
          cp $TMPDIR/edited.json "$t"; $inst $TMPDIR/in3.json "$dir"
          [ "$(nbackups)" = 3 ] || fail "backups collided, got $(nbackups)"

          # 5: symlink is replaced, never written through
          echo '{"store":true}' > $TMPDIR/target.json
          rm -f "$t"
          ln -s $TMPDIR/target.json "$t"
          $inst $TMPDIR/in2.json "$dir"
          [ -f "$t" ] && [ ! -L "$t" ] || fail "symlink not replaced"
          [ "$(jq -c . "$t")" = '{"a":9}' ] || fail "content wrong after symlink replace"
          [ "$(cat $TMPDIR/target.json)" = '{"store":true}' ] || fail "symlink target was modified"

          # 6: unmanaged existing file (no hash file) is backed up
          rm -rf "$HOME/.other"; mkdir "$HOME/.other"
          echo '{"mine":1}' > "$HOME/.other/settings.json"
          $inst $TMPDIR/in1.json "$HOME/.other"
          [ "$(find "$HOME/.other" -maxdepth 1 -name 'settings.json.user-edit-*' | wc -l)" = 1 ] \
            || fail "unmanaged file not backed up"
          grep -q mine "$HOME"/.other/settings.json.user-edit-* || fail "unmanaged backup content"

          # 8: invalid source leaves everything untouched
          echo 'not json' > $TMPDIR/bad.json
          snap=$(sum "$t")
          if $inst $TMPDIR/bad.json "$dir"; then fail "invalid JSON accepted"; fi
          if $inst $TMPDIR/missing.json "$dir"; then fail "missing source accepted"; fi
          [ "$snap" = "$(sum "$t")" ] || fail "file changed on invalid input"
          [ "$(cat "$h")" = "$snap" ] || fail "hash changed on invalid input"
          [ -z "$(find "$dir" -maxdepth 1 -name '.settings.*')" ] || fail "temp file left behind"

          echo "ok: installer writes a real file, idempotent, backs up edits, replaces symlinks" > $out
        '';
    };
}
