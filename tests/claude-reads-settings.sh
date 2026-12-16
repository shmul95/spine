#!/usr/bin/env bash
# Manual probe (not a Nix check: needs network and an existing claude login).
# Renders the settings composer with stub fragments, installs the result into a
# temporary configDir with the real installer, and runs the real `claude` with
# `--settings <that file>`. The probe sets an env var in the rendered settings and
# asks claude to echo it from a shell, so the file's effect is observable.
# The real ~/.claude/settings.json is hashed before and after and must not change.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
real=$HOME/.claude/settings.json
hash_real() { sha256sum "$real" 2>/dev/null | cut -d' ' -f1 || echo absent; }
[ -e "$real" ] || hash_real() { echo absent; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
marker=SPINE_PROBE_$RANDOM$RANDOM

echo "== render stub fragments through the composer"
nix eval --impure --json --option connect-timeout 10 --option stalled-download-timeout 30 --expr '
  let
    f = builtins.getFlake "'"$root"'";
    pkgs = f.inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
    hm = f.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        f.homeManagerModules.default
        {
          home.username = "spine-probe";
          home.homeDirectory = "/home/spine-probe";
          home.stateVersion = "25.05";
          programs.agentConfig.enable = true;
          programs.agentConfig.settings = {
            packA.env.SPINE_PROBE = "'"$marker"'";
            packB.statusLine = { type = "command"; command = "echo probe"; };
          };
        }
      ];
    };
  in hm.config.programs.agentConfig.rendered' > "$work/rendered.json"

echo "== install with the real installer into a temp configDir"
installer=$(nix build --impure --no-link --print-out-paths --option connect-timeout 10 --option stalled-download-timeout 30 --expr '
  import "'"$root"'/modules/_settings-install.nix" {
    pkgs = (builtins.getFlake "'"$root"'").inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
  }')
"$installer/bin/spine-settings-install" "$work/rendered.json" "$work/cfg"
f=$work/cfg/settings.json
jq -e --arg m "$marker" '.env.SPINE_PROBE == $m and .statusLine.command == "echo probe"' "$f" >/dev/null

before=$(hash_real)
echo "== claude --settings $f (real settings hash before: $before)"
out=$(claude --settings "$f" --allowedTools 'Bash(printenv SPINE_PROBE)' -p \
  'Run the shell command `printenv SPINE_PROBE` and reply with exactly its output and nothing else.' \
  --output-format text 2>&1) || { echo "claude exited non-zero:" >&2; echo "$out" >&2; exit 1; }
echo "claude said: $out"
grep -q "$marker" <<<"$out" || { echo "FAIL: marker $marker not seen; settings file not applied" >&2; exit 1; }

echo "== behaviour on an invalid settings file (informational)"
echo '{ not json' > "$work/bad.json"
claude --settings "$work/bad.json" -p 'Reply with exactly: SETTINGS_OK' --output-format text 2>&1 | head -5 \
  || true

after=$(hash_real)
[ "$before" = "$after" ] || { echo "FAIL: ~/.claude/settings.json changed ($before -> $after)" >&2; exit 1; }
echo "ok: claude applied the composed settings file; ~/.claude/settings.json unchanged ($after)"
