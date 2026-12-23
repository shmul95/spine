{ inputs, ... }: {
  perSystem = { pkgs, ... }:
    let
      lib = pkgs.lib;

      # The ONE place spine names its roots (test data about spine's own
      # inputs, not cascade logic). Everything below a root is reached through
      # the root and must not appear as a spine input or `inputs.<name>`.
      roots = [ "tshmux" "zshmul" "shmulvim" "shmulcode" "hermes-shmulsidian" "hyprmux" ];
      infra = [ "nixpkgs" "flake-parts" "import-tree" "home-manager" ];
      allowed = roots ++ infra;
      actual = lib.sort lib.lessThan (builtins.attrNames (removeAttrs inputs [ "self" ]));
      expected = lib.sort lib.lessThan allowed;
      inputFailures = lib.optional (actual != expected)
        "spine flake inputs ${builtins.toJSON actual} differ from roots+infrastructure ${builtins.toJSON expected}";

      allowedWords = lib.concatStringsSep " " allowed;

      # Shared shell helpers. Production module = modules/*.nix whose name does
      # not start with "checks". Comments are stripped before any grep.
      common = ''
        set -u
        fail() { echo "FAIL: $*" >&2; exit 1; }
        prod() { find "$1" -maxdepth 1 -name '*.nix' ! -name 'checks*' | sort; }
        strip() { sed 's/#.*$//' "$1"; }
        # names after `inputs.` (bare or quoted), one per line
        input_refs() {
          for f in "$@"; do strip "$f"; done \
            | grep -Eo 'inputs\.("[^"]+"|[A-Za-z_][A-Za-z0-9_-]*)' \
            | sed -e 's/^inputs\.//' -e 's/"//g' || true
        }
        # bad = a non-allowed input name referenced
        bad_inputs() {
          input_refs "$@" | sort -u | while read -r n; do
            [ -z "$n" ] && continue
            case " ${allowedWords} " in *" $n "*) ;; *) echo "$n" ;; esac
          done
        }
        # child-only option paths outside the suite-default form
        bad_options() {
          for f in "$@"; do
            strip "$f" | grep -En \
              -e 'programs\.("?vigil-tmux"?|gsd|rea|shmulsidian)\b' \
              -e 'shmulcode\.shmulsidian\b' \
              -e 'api_key_file' || true
            strip "$f" | grep -En 'programs\.djinn\.[A-Za-z_]+ *=' | grep -v mkDefault || true
          done
        }
      '';
    in {
      checks.roots-only = pkgs.runCommand "spine-roots-only"
        { nativeBuildInputs = [ pkgs.gnugrep pkgs.gnused pkgs.findutils pkgs.coreutils ]; } ''
        ${common}
        ${lib.optionalString (inputFailures != [ ]) ''
          printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" inputFailures)} >&2
          exit 1
        ''}

        # planted-violation controls
        d=$TMPDIR/plant; mkdir -p $d
        echo 'x = inputs.djinn.homeManagerModules.default;' > $d/a.nix
        echo 'x = inputs."vigil-tmux".homeManagerModules.default;' > $d/b.nix
        echo 'x = inputs.tshmux.homeManagerModules.default;' > $d/c.nix
        echo '# inputs.djinn mentioned in a comment only' > $d/d.nix
        echo 'programs.djinn.enable = true;' > $d/e.nix
        echo 'programs."vigil-tmux".enable = lib.mkDefault true;' > $d/f.nix
        echo 'programs.djinn.model = lib.mkDefault "x";' > $d/g.nix
        echo 'programs.shmulcode.shmulsidian.enable = true;' > $d/h.nix
        for f in a b; do
          [ -n "$(bad_inputs $d/$f.nix)" ] || fail "control: planted $f.nix (non-root input) was not flagged"
        done
        for f in c d; do
          [ -z "$(bad_inputs $d/$f.nix)" ] || fail "control: $f.nix wrongly flagged as non-root input"
        done
        for f in e f h; do
          [ -n "$(bad_options $d/$f.nix)" ] || fail "control: planted $f.nix (child-only option) was not flagged"
        done
        [ -z "$(bad_options $d/g.nix)" ] || fail "control: suite-default djinn value was flagged"

        files=$(prod ${./.})
        [ -n "$files" ] || fail "no production modules found"
        n=$(echo "$files" | wc -l)
        b=$(bad_inputs $files)
        [ -z "$b" ] || fail "production modules reference non-root inputs: $b"
        o=$(bad_options $files)
        [ -z "$o" ] || fail "production modules set child-only options outside the suite-default form: $o"
        echo "ok: inputs are roots only; $n production modules reference only roots and infrastructure" > $out
      '';

      checks.defaults-rule = pkgs.runCommand "spine-defaults-rule"
        { nativeBuildInputs = [ pkgs.gnugrep pkgs.gnused pkgs.findutils pkgs.coreutils ]; } ''
        ${common}
        # no mkForce / mkOverride in production modules; REDUNDANT re-sets
        # (value equals the child's own option default, audited in 14-AUDIT.md)
        # are flagged per file.
        bad_force() { for f in "$@"; do strip "$f" | grep -En 'mkForce|mkOverride' || true; done; }
        bad_redundant() {
          for f in "$@"; do
            case "$(basename "$f")" in
              tshmux.nix) re='installPackage|setAsDefaultTmux|enableSessionRestore|clipboard\.enable' ;;
              zshmul.nix) re='^ *enable *=|extraPackages' ;;
              shmulvim.nix) re='^ *enable *=|clipboard\.provider' ;;
              *) continue ;;
            esac
            strip "$f" | grep -En "$re" || true
          done
        }

        # controls
        d=$TMPDIR/plant; mkdir -p $d
        echo 'programs.x.y = lib.mkForce true;' > $d/a.nix
        echo 'programs.x.y = lib.mkOverride 900 true;' > $d/b.nix
        echo 'programs.x.enable = lib.mkDefault true;' > $d/c.nix
        echo 'programs.x.y = lib.mkForce true;' > $d/checks-fixture.nix
        printf 'installPackage = lib.mkDefault true;\n' > $d/tshmux.nix
        [ -n "$(bad_force $d/a.nix)" ] || fail "control: planted mkForce was not flagged"
        [ -n "$(bad_force $d/b.nix)" ] || fail "control: planted mkOverride was not flagged"
        [ -z "$(bad_force $d/c.nix)" ] || fail "control: sanctioned enable = lib.mkDefault true was flagged"
        sel=$(prod $d | xargs -n1 basename | tr '\n' ' ')
        case "$sel" in *checks-fixture.nix*) fail "control: checks*.nix not excluded from production set ($sel)" ;; esac
        case "$sel" in *a.nix*) ;; *) fail "control: production set lost a.nix ($sel)" ;; esac
        [ -n "$(bad_redundant $d/tshmux.nix)" ] || fail "control: planted redundant installPackage was not flagged"
        printf '  enable = lib.mkDefault true;\n' > $d/zshmul.nix
        [ -n "$(bad_redundant $d/zshmul.nix)" ] || fail "control: planted redundant zshmul enable was not flagged"
        printf '      djinn.enable = lib.mkDefault true;\n' > $d/shmulvim.nix
        [ -z "$(bad_redundant $d/shmulvim.nix)" ] || fail "control: sanctioned djinn.enable suite default was flagged"

        files=$(prod ${./.})
        [ -n "$files" ] || fail "no production modules found"
        f=$(bad_force $files)
        [ -z "$f" ] || fail "mkForce/mkOverride in production modules: $f"
        r=$(bad_redundant $files)
        [ -z "$r" ] || fail "redundant re-set of a child default: $r"
        echo "ok: no mkForce/mkOverride and no redundant defaults in $(echo "$files" | wc -l) production modules" > $out
      '';
    };
}
