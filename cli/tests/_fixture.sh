# Shared fake-remote / flake.lock builders. Sourced by tests, never run on its
# own (the leading underscore keeps it out of run.sh's [a-z]*.sh glob).
# No `set -e`: callers decide.

GH=""
WORK=""

# mk_world DIR: fresh fake GitHub under DIR; points SPINE_GITHUB_BASE at it.
mk_world() {
  rm -rf "$1"
  GH=$1/gh
  WORK=$1/work
  mkdir -p "$GH/o" "$WORK"
  export SPINE_GITHUB_BASE=$GH
}

# mk_remote NAME [BRANCH]: bare repo o/NAME with main + tag v1.0.0, and an
# optional extra branch BRANCH whose head differs from main (HEAD stays main).
mk_remote() {
  local n=$1 w=$WORK/$1
  git init -q -b main "$w"
  git -C "$w" commit -q --allow-empty -m init
  git -C "$w" tag v1.0.0
  if [ -n "${2:-}" ]; then
    git -C "$w" checkout -q -b "$2"
    git -C "$w" commit -q --allow-empty -m "branch $2"
    git -C "$w" checkout -q main
  fi
  git init -q --bare -b main "$GH/o/$n.git"
  git -C "$w" push -q "$GH/o/$n.git" --all
  git -C "$w" push -q "$GH/o/$n.git" --tags
}

# remote_rev NAME REF: current rev of REF in the fake remote.
remote_rev() { git -C "$GH/o/$1.git" rev-parse "$2"; }

# advance_remote NAME BRANCH: push one new commit to BRANCH.
advance_remote() {
  local w=$WORK/$1
  git -C "$w" checkout -q "$2"
  git -C "$w" commit -q --allow-empty -m "advance"
  git -C "$w" push -q "$GH/o/$1.git" "$2"
  git -C "$w" checkout -q main
}

# lock_node REPO REV [REF]: JSON for one locked github node.
lock_node() {
  jq -n --arg r "$1" --arg v "$2" --arg ref "${3:-}" '
    {locked: {type: "github", owner: "o", repo: $r, rev: $v},
     original: ({type: "github", owner: "o", repo: $r} + (if $ref == "" then {} else {ref: $ref} end))}'
}

# mk_lock FILE GSDREV REAREV SHMULREV: host lock with the spine node.
#  - spine.gsd is a follows array resolving through spine.gsd0 (follows chain)
#  - rea tracks branch nixos-unstable (original.ref), not the remote HEAD
#  - shmulcode.inputs.gsd follows ["spine","gsd"]; nixpkgs follows ["nixpkgs"]
mk_lock() {
  jq -n \
    --argjson gsd "$(lock_node gsd "$2" main)" \
    --argjson rea "$(lock_node rea "$3" nixos-unstable)" \
    --argjson sc "$(lock_node shmulcode "$4")" \
    --argjson np "$(lock_node nixpkgs "$(printf '%040d' 7)" nixos-unstable)" '
    {version: 7, root: "root", nodes: {
      root: {inputs: {spine: "spine", nixpkgs: "nixpkgs"}},
      nixpkgs: $np,
      spine: {inputs: {gsd: ["spine", "gsd0"], gsd0: "gsd", rea: "rea",
                       shmulcode: "shmulcode", nixpkgs: ["nixpkgs"]}},
      gsd: $gsd, rea: $rea,
      shmulcode: ($sc + {inputs: {gsd: ["spine", "gsd"]}})}}' >"$1"
}

# mk_lock_old FILE VIMREV: older spine pin as in the real hosts lock: the spine
# node has no gsd/rea/shmulcode entries, only nixpkgs (follows) and shmulvim.
mk_lock_old() {
  jq -n --argjson vim "$(lock_node shmulvim "$2" main)" \
    --argjson np "$(lock_node nixpkgs "$(printf '%040d' 7)" nixos-unstable)" '
    {version: 7, root: "root", nodes: {
      root: {inputs: {spine: "spine", nixpkgs: "nixpkgs"}},
      nixpkgs: $np,
      spine: {inputs: {nixpkgs: ["nixpkgs"], shmulvim: "shmulvim"}},
      shmulvim: $vim}}' >"$1"
}

# mk_lock_nospine FILE: lock whose root has no spine input.
mk_lock_nospine() {
  jq -n '{version: 7, root: "root", nodes: {root: {inputs: {}}}}' >"$1"
}

# mk_hosts_clone DIR: a clean, pushed clone DIR/hosts of a fake GitHub repo
# shmul95/hosts. origin is the ssh url git@github.com:shmul95/hosts.git, which
# a url rewrite (appended after index 0 so protocol.file.allow stays) maps to
# the bare repo under DIR/gh. Sets H (clone) and HB (bare repo).
mk_hosts_clone() {
  local d=$1
  rm -rf "$d"
  mkdir -p "$d/gh/shmul95"
  HB=$d/gh/shmul95/hosts.git
  H=$d/hosts
  git init -q --bare -b main "$HB"
  git init -q -b main "$H"
  echo '{}' >"$H/flake.nix"
  git -C "$H" add flake.nix
  git -C "$H" commit -q -m init
  git -C "$H" remote add origin git@github.com:shmul95/hosts.git
  export GIT_CONFIG_COUNT=2
  export GIT_CONFIG_KEY_1="url.file://$d/gh/.insteadOf"
  export GIT_CONFIG_VALUE_1="git@github.com:"
  git -C "$H" push -q -u origin main
}

# gate_clean FILE: succeeds only if FILE (comments stripped) has no direct
# privilege-elevation word, no sed/awk and no git write verbs.
gate_clean() {
  ! { grep -v "^ *#" "$1" | grep -E "(^|[^-[:alnum:]_])sudo\b|\bsed\b|\bawk\b|git (commit|add|push)" >/dev/null; }
}

# rev40 C: a 40-char fake rev made of the hex digit C.
rev40() { printf '%s' "$1" | tr -d '\n' | { read -r c; printf "${c}%.0s" $(seq 40); }; }

# mk_nix_stub DIR: stub `nix` in DIR (put DIR first on PATH). Appends argv to
# $STUB_LOG. `flake update ... --flake F`: exits 1 untouched when STUB_NIX_FAIL=1,
# else rewrites F/flake.lock: gsd node rev from STUB_NEW_GSD, spine node rev from
# STUB_NEW_SPINE (each only when set). Everything else exits 0.
mk_nix_stub() {
  mkdir -p "$1"
  {
    echo "#!$BASH"
    cat <<'STUB'
echo "nix $*" >> "$STUB_LOG"
[ "${1:-}" = flake ] && [ "${2:-}" = update ] || exit 0
[ "${STUB_NIX_FAIL:-0}" = 1 ] && exit 1
f=""
while [ $# -gt 0 ]; do [ "$1" = --flake ] && f=$2; shift; done
jq --arg g "${STUB_NEW_GSD:-}" --arg s "${STUB_NEW_SPINE:-}" '
  (if $g != "" then .nodes.gsd.locked.rev = $g else . end)
  | (if $s != "" then .nodes.spine.locked.rev = $s else . end)' "$f/flake.lock" > "$f/flake.lock.new"
mv "$f/flake.lock.new" "$f/flake.lock"
STUB
  } >"$1/nix"
  chmod +x "$1/nix"
}

# mk_lock_tree FILE: nested host lock (the phase-14 shape). Revs are read from the
# fake remotes of the same names (callers mk_remote every name in TREE_NAMES first).
#   spine -> shmulcode -> gsd, rea, shmulsidian-pack ; spine -> tshmux -> vigil-tmux
#   spine -> shmulvim -> djinn ; spine -> hermes-shmulsidian -> shmulsidian-pack (follows)
TREE_NAMES="gsd rea shmulcode shmulvim tshmux vigil-tmux djinn hermes-shmulsidian shmulsidian-pack"
mk_lock_tree() {
  local n args=()
  for n in $TREE_NAMES; do
    args+=(--argjson "n_${n//-/_}" "$(lock_node "$n" "$(remote_rev "$n" main)" main)")
  done
  jq -n "${args[@]}" \
    --argjson np "$(lock_node nixpkgs "$(printf '%040d' 7)" nixos-unstable)" '
    {version: 7, root: "root", nodes: {
      root: {inputs: {spine: "spine", nixpkgs: "nixpkgs"}},
      nixpkgs: $np,
      spine: {inputs: {nixpkgs: ["nixpkgs"], shmulcode: "shmulcode", tshmux: "tshmux",
                       shmulvim: "shmulvim", "hermes-shmulsidian": "hermes-shmulsidian"}},
      gsd: $n_gsd, rea: $n_rea, djinn: $n_djinn, "vigil-tmux": $n_vigil_tmux,
      "shmulsidian-pack": $n_shmulsidian_pack,
      shmulcode: ($n_shmulcode + {inputs: {gsd: "gsd", rea: "rea", "shmulsidian-pack": "shmulsidian-pack", nixpkgs: ["nixpkgs"]}}),
      tshmux: ($n_tshmux + {inputs: {"vigil-tmux": "vigil-tmux", nixpkgs: ["nixpkgs"]}}),
      shmulvim: ($n_shmulvim + {inputs: {djinn: "djinn"}}),
      "hermes-shmulsidian": ($n_hermes_shmulsidian + {inputs: {"shmulsidian-pack": ["spine", "shmulcode", "shmulsidian-pack"]}})}}' >"$1"
}

# mk_tree_world DIR: fake remotes for every TREE_NAMES entry + nested lock.
mk_tree_world() {
  local n
  mk_world "$1"
  for n in $TREE_NAMES; do mk_remote "$n"; done
  mk_lock_tree "$1/flake.lock"
  : >"$1/flake.nix"
}
