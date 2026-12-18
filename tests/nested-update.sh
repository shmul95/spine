#!/usr/bin/env bash
# Offline proof of how `nix flake update` treats nested inputs (14-07, TREE-08).
# Scratch git+file repos in a mktemp dir: top -> root -> leaf (and leaf2 for follows).
# Prints every observed fact and exits non-zero when one differs from the claim the
# weekly workflow depends on, so a future nix behaviour change is caught.
set -euo pipefail

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export HOME=$W/home XDG_CACHE_HOME=$W/cache XDG_CONFIG_HOME=$W/config
mkdir -p "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
export NIX_CONFIG="experimental-features = nix-command flakes
flake-registry =
accept-flake-config = false"

fails=0
fact() { echo "fact: $1"; }
check() { # check DESC ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then echo "  ok: $1"; else echo "  FAIL: $1 (got '$2', expected '$3')" >&2; fails=$((fails + 1)); fi
}

mkrepo() { # mkrepo DIR FLAKE-TEXT
  git init -q -b main "$1"
  printf '%s\n' "$2" >"$1/flake.nix"
  git -C "$1" add flake.nix
  git -C "$1" commit -q -m init
}
bump() { git -C "$1" commit -q --allow-empty -m "bump $2"; git -C "$1" rev-parse HEAD; }
locked() { jq -r --arg n "$2" '.nodes[$n].locked.rev' "$1/flake.lock"; }
node_of() { # node_of LOCKDIR ROOTINPUT LEAFINPUT -> node key of root.<leaf> resolved
  jq -r --arg r "$2" --arg l "$3" '.nodes[.nodes.root.inputs[$r]].inputs[$l]
    | if type == "array" then "follows" else . end' "$1/flake.lock"
}

mkrepo "$W/leaf" '{ outputs = _: { }; }'
mkrepo "$W/leaf2" '{ outputs = _: { }; }'
mkrepo "$W/root" "{ inputs.leaf.url = \"git+file://$W/leaf\"; outputs = _: { }; }"
nix flake lock "$W/root" >/dev/null 2>&1
git -C "$W/root" add flake.lock
git -C "$W/root" commit -q -m lock
mkrepo "$W/top" "{ inputs.root.url = \"git+file://$W/root\"; outputs = _: { }; }"
nix flake lock "$W/top" >/dev/null 2>&1

leaf_node=$(node_of "$W/top" root leaf)
old=$(locked "$W/top" "$leaf_node")
fact "initial locked leaf rev $old"

new=$(bump "$W/leaf" 1)
# root moves on but does NOT bump its own lock: its flake.lock still pins the old leaf
bump "$W/root" 1 >/dev/null

echo "== (1) nix flake update root"
nix flake update root --flake "$W/top" >/dev/null 2>&1
check "root update leaves the nested leaf at its locked rev" "$(locked "$W/top" "$leaf_node")" "$old"

echo "== (2) nix flake update root/leaf"
nix flake update root/leaf --flake "$W/top" >/dev/null 2>&1
check "nested path moves the leaf to the latest rev" "$(locked "$W/top" "$leaf_node")" "$new"

echo "== (3) path through a follows edge"
cd "$W/top"
cat >flake.nix <<NIX
{ inputs.root.url = "git+file://$W/root";
  inputs.leaf2.url = "git+file://$W/leaf2";
  inputs.root.inputs.leaf.follows = "leaf2";
  outputs = _: { }; }
NIX
nix flake lock >/dev/null 2>&1
check "leaf now follows leaf2 in the lock" "$(node_of "$W/top" root leaf)" "follows"
leaf2_old=$(locked "$W/top" leaf2)
bump "$W/leaf2" 1 >/dev/null
cp flake.lock "$W/before.lock"
rc=0
nix flake update root/leaf >"$W/f.out" 2>&1 || rc=$?
check "follows path exits 0" "$rc" "0"
check "follows path warns" "$(grep -c "warning: 'root/leaf' does not match any input" "$W/f.out" || true)" "1"
check "follows path changes nothing" "$(cmp -s "$W/before.lock" flake.lock && echo same || echo changed)" "same"

echo "== (4) non-matching path"
rc=0
nix flake update nonesuch >"$W/g.out" 2>&1 || rc=$?
check "non-matching path exits 0" "$rc" "0"
check "non-matching path warns" "$(grep -c "does not match any input" "$W/g.out" || true)" "1"
check "non-matching path changes nothing" "$(cmp -s "$W/before.lock" flake.lock && echo same || echo changed)" "same"

echo "== (5) the shared node is refreshed through its target path"
nix flake update leaf2 >/dev/null 2>&1
check "leaf2 moved" "$([ "$(locked "$W/top" leaf2)" != "$leaf2_old" ] && echo moved || echo same)" "moved"

if [ "$fails" -ne 0 ]; then echo "nested-update: $fails fact(s) differ from the documented nix behaviour" >&2; exit 1; fi
echo "nested-update: all facts hold"
