#!/usr/bin/env bash
# Manual probe (needs the locked gsd input to be buildable/cached).
# Builds gsd-claude-config of the gsd rev locked in spine's flake.lock and asserts:
#   1. its settings fragment never references gsd-check-update (no self-update hook wired)
#   2. its gsd-update skill is the Nix substitute (names `nix flake update`, no npm/npx)
# Negative control: a fragment with an injected check-update hook must fail check 1.
# Note: the hook script files (hooks/gsd-check-update*.js) still ship in the store
# output but are inert because nothing wires them; the probe checks wiring, not files.
# Prints OK only when both real checks pass and the control fails. Never SKIPs.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

ref=$(nix flake metadata --json "$root" | jq -er '.locks.nodes.gsd.locked | "github:\(.owner)/\(.repo)/\(.rev)"') \
  || fail "cannot resolve locked gsd rev"
echo "== locked gsd: $ref"
out=$(timeout 600 nix build "$ref#gsd-claude-config" --no-link --print-out-paths) \
  || fail "build of gsd-claude-config failed"
[ -d "$out" ] || fail "no output dir: $out"
frag=$out/settings-fragment.json
[ -f "$frag" ] || fail "no settings-fragment.json in $out"

no_check_update() { jq -e '[.. | strings | select(test("gsd-check-update"))] | length == 0' "$1" >/dev/null; }

no_check_update "$frag" || fail "real fragment references gsd-check-update"
echo "real fragment: no gsd-check-update reference"

skill=$(find "$out/skills" -path '*gsd-update*' -name SKILL.md | head -n1)
[ -n "$skill" ] || fail "gsd-update skill missing"
grep -q 'nix flake update' "$skill" || fail "substitute skill does not name nix flake update"
if grep -Eq 'npm install|npx' "$skill"; then fail "skill still mentions npm install/npx"; fi
echo "skill: $skill is the Nix substitute"

# negative control
jq '.hooks.SessionStart += [{"hooks":[{"type":"command","command":"node /x/hooks/gsd-check-update.js"}]}]' "$frag" >"$work/planted.json"
if no_check_update "$work/planted.json"; then fail "negative control did not trip: probe is not live"; fi
echo "control: planted check-update hook correctly detected"

echo OK
