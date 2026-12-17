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
