{ self, ... }: {
  perSystem = { pkgs, ... }:
    let
      lib = pkgs.lib;

      # ---- compose-audit (COMP-04): spine has no gsd/rea enable logic -------------
      # Production modules = every modules/*.nix whose name does not start with
      # "checks" (this includes the underscore helpers). Only ENABLE LOGIC is banned;
      # the bare words gsd/rea stay allowed (comments, `spine update` reporting).
      # Exceptions need an entry here with a comment saying why. Empty today.
      auditAllow = [ ];
      auditRegex = "programs\\.(gsd|rea)\\b|shmulcode\\.(gsd|rea)\\b|\\b(gsd|rea)\\.enable\\b|programs\\.shmulsidian\\b|shmulcode\\.shmulsidian\\b|\\bshmulsidian\\.enable\\b";
      moduleNames = lib.filter
        (n: lib.hasSuffix ".nix" n && !lib.hasPrefix "checks" n && !lib.elem n auditAllow)
        (builtins.attrNames (lib.filterAttrs (_: t: t == "regular") (builtins.readDir ./.)));
      moduleFiles = map (n: ./${n}) moduleNames;

      # ---- shmulcode-compose (COMP-03): real composer + real installer ------------
      mkHm = extra: self.inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          self.homeManagerModules.default
          {
            home.username = "spine-compose";
            home.homeDirectory = "/home/spine-compose";
            home.stateVersion = "25.05";
            home.enableNixpkgsReleaseCheck = false;
            programs.agentConfig.enable = true;
          }
          extra
        ];
      };
      rendered = c: c.config.programs.agentConfig.rendered;
      failedAssertions = c:
        map (a: a.message) (builtins.filter (a: !a.assertion) c.config.assertions);

      gsdOn = mkHm { programs.shmulcode.gsd.enable = true; };
      gsdOff = mkHm { };
      reaOn = mkHm { programs.shmulcode.rea.enable = true; };
      forcedOff = mkHm {
        programs.shmulcode.gsd.enable = true;
        programs.gsd.enable = lib.mkForce false;
      };
      noComposer = mkHm {
        programs.shmulcode.gsd.enable = true;
        programs.agentConfig.enable = lib.mkForce false;
      };

      gsdKeys = builtins.attrNames (rendered gsdOn);
      # the gsd pack's own fragment, read from the composer registry
      gsdFragmentKeys = builtins.attrNames gsdOn.config.programs.agentConfig.settings.gsd or { };
      otherPacks = lib.filter (n: n != "gsd") (builtins.attrNames gsdOn.config.programs.agentConfig.settings);

      failures =
        lib.optional (!(rendered gsdOn ? statusLine && rendered gsdOn ? hooks))
          "gsd on: rendered lacks statusLine/hooks (${builtins.toJSON gsdKeys})"
        ++ lib.optional (gsdKeys != lib.sort builtins.lessThan gsdFragmentKeys)
          "gsd on: rendered keys ${builtins.toJSON gsdKeys} differ from the gsd fragment keys ${builtins.toJSON gsdFragmentKeys}"
        ++ lib.optional (otherPacks != [ ])
          "gsd on: fragments from other packs present: ${builtins.toJSON otherPacks}"
        ++ lib.optional (rendered gsdOff != { })
          "gsd off: rendered must be {} (${builtins.toJSON (rendered gsdOff)})"
        ++ lib.optional (!(reaOn.config.programs.rea.enable && lib.isStorePath (toString reaOn.config.programs.rea.mcpConfigFile)))
          "rea on: programs.rea.mcpConfigFile must be a store path"
        ++ lib.optional (rendered reaOn != { })
          "rea on: rea must add no settings fragment (${builtins.toJSON (rendered reaOn)})"
        ++ lib.optional (rendered forcedOff != { })
          "host mkForce false on programs.gsd must win over the shmulcode master (${builtins.toJSON (rendered forcedOff)})"
        ++ lib.optional (rendered noComposer != null)
          "composer disabled: rendered must be null"
        ++ lib.optional (failedAssertions noComposer != [ ])
          "composer module present but disabled: the missing-composer assertion must not fire (${builtins.toJSON (failedAssertions noComposer)})"
        ++ lib.optional (failedAssertions gsdOn != [ ])
          "gsd on: unexpected failed assertions (${builtins.toJSON (failedAssertions gsdOn)})";

      onJson = pkgs.writeText "compose-on.json" (builtins.toJSON (rendered gsdOn));
      offJson = pkgs.writeText "compose-off.json" (builtins.toJSON (rendered gsdOff));
      installer = import ./_settings-install.nix { inherit pkgs; };
    in {
      checks.compose-audit = pkgs.runCommand "spine-compose-audit"
        { nativeBuildInputs = [ pkgs.gnugrep pkgs.coreutils ]; } ''
        set -u
        re=${lib.escapeShellArg auditRegex}
        fail() { echo "FAIL: $*" >&2; exit 1; }

        # control: the grep must catch enable logic and ignore bare words
        d=$TMPDIR/plant; mkdir -p $d
        echo 'programs.gsd.enable = lib.mkDefault true;' > $d/a.nix
        echo 'programs.rea.enable = true;' > $d/b.nix
        echo 'programs.shmulcode.shmulsidian.enable = true;' > $d/e.nix
        echo 'programs.shmulsidian.enable = true;' > $d/f.nix
        echo 'programs.shmulcode.gsd.enable = true;' > $d/c.nix
        echo '# spine update reports the gsd and rea pack versions' > $d/d.nix
        for f in a b c e f; do
          grep -Eqi "$re" $d/$f.nix || fail "control: planted $f.nix was not flagged"
        done
        if grep -Eqi "$re" $d/d.nix; then fail "control: comment-only mention was flagged"; fi

        files="${lib.concatStringsSep " " (map (f: "${f}") moduleFiles)}"
        for f in $files; do [ -r "$f" ] || fail "audited file unreadable: $f"; done
        # grep exit 1 == no match == pass; 0 (match) and 2 (error) both fail
        rc=0
        grep -Eni "$re" $files || rc=$?
        [ "$rc" = 1 ] || fail "spine production modules must contain no gsd/rea enable logic (grep rc=$rc)"
        echo "ok: ${toString (builtins.length moduleNames)} production modules free of gsd/rea enable logic" > $out
      '';

      checks.shmulcode-compose = pkgs.runCommand "spine-shmulcode-compose"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.findutils pkgs.gnugrep ]; } ''
        set -euo pipefail
        ${lib.optionalString (failures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" failures)} >&2
          exit 1
        ''}
        export HOME=$TMPDIR/home
        mkdir -p "$HOME"
        inst=${installer}/bin/spine-settings-install
        fail() { echo "FAIL: $*" >&2; exit 1; }
        nbackups() { find "$1" -maxdepth 1 -name 'settings.json.user-edit-*' | wc -l; }

        # clean flip: ON then OFF, nobody edited the file
        cfg=$HOME/clean
        $inst ${onJson} "$cfg"
        jq -e 'has("statusLine") and has("hooks")' "$cfg/settings.json" >/dev/null \
          || fail "ON install lacks statusLine/hooks"
        $inst ${offJson} "$cfg"
        jq -e '(has("statusLine")|not) and (has("hooks")|not)' "$cfg/settings.json" >/dev/null \
          || fail "OFF install still has statusLine/hooks"
        [ "$(nbackups "$cfg")" = 0 ] || fail "clean flip created a user-edit backup"
        [ "$(cat "$cfg/.spine-settings.sha256")" = "$(sha256sum "$cfg/settings.json" | cut -d' ' -f1)" ] \
          || fail "recorded hash not updated after OFF install"

        # control: a hand edit between the two runs yields exactly one backup
        cfg=$HOME/edited
        $inst ${onJson} "$cfg"
        echo '{"x":1}' > "$cfg/settings.json"
        $inst ${offJson} "$cfg"
        [ "$(nbackups "$cfg")" = 1 ] || fail "hand-edited flip: expected exactly one backup, got $(nbackups "$cfg")"
        jq -e '(has("statusLine")|not) and (has("hooks")|not)' "$cfg/settings.json" >/dev/null \
          || fail "hand-edited flip: OFF content not installed"

        echo "ok: real composer renders the gsd fragment and the installer removes it on flip" > $out
      '';
    };
}
