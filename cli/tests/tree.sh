set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

# shellcheck disable=SC1091
. "$(dirname "$0")/_fixture.sh"
SRC=${SPINE_SH:?}

case_nested_rows_once() {
  D=$(mktemp -d -p "$T"); mk_tree_world "$D"
  local out n name
  out=$($SPINE_BIN --flake "$D" status) || return 1
  for name in $TREE_NAMES; do
    n=$(echo "$out" | grep -cE "^$name +[0-9a-f]{8} .* ok$") || true
    [ "$n" -eq 1 ] || { echo "row $name count $n"; return 1; }
  done
  ! echo "$out" | grep -E '^nixpkgs ' >/dev/null
}
case_old_locks_unchanged() {
  D=$(mktemp -d -p "$T"); mk_world "$D"; mk_remote shmulvim
  mk_lock_old "$D/flake.lock" "$(remote_rev shmulvim main)"; : >"$D/flake.nix"
  $SPINE_BIN --flake "$D" status | grep -E '^shmulvim +.* ok$' >/dev/null
}
case_tree_shape() {
  D=$(mktemp -d -p "$T"); mk_tree_world "$D"
  local out
  out=$($SPINE_BIN --flake "$D" status --tree) || return 1
  echo "$out" | grep -E '^root$' >/dev/null || return 1
  echo "$out" | grep -E '^  spine ' >/dev/null || return 1
  echo "$out" | grep -E '^    shmulcode +[0-9a-f]{7} +ok$' >/dev/null || return 1
  echo "$out" | grep -E '^      gsd +[0-9a-f]{7} +ok$' >/dev/null || return 1
  echo "$out" | grep -E '^      vigil-tmux +[0-9a-f]{7} +ok$' >/dev/null || return 1
  echo "$out" | grep -E '^      djinn +[0-9a-f]{7} +ok$' >/dev/null || return 1
  echo "$out" | grep -E '^    nixpkgs -> nixpkgs$' >/dev/null || return 1
  # shared leaf: full node once under shmulcode, follows edge under hermes
  [ "$(echo "$out" | grep -cE '^ +shmulsidian-pack +[0-9a-f]{7}')" -eq 1 ] || return 1
  echo "$out" | grep -E '^      shmulsidian-pack -> spine/shmulcode/shmulsidian-pack$' >/dev/null
}
case_unresolved_follows() {
  D=$(mktemp -d -p "$T"); mk_tree_world "$D"
  jq '.nodes.shmulvim.inputs.djinn = ["spine","nope","djinn"]' "$D/flake.lock" >"$D/l" && mv "$D/l" "$D/flake.lock"
  local out rc
  out=$($SPINE_BIN --flake "$D" status --tree 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] && echo "$out" | grep -E 'djinn -> \?$' >/dev/null
}
case_cycle_terminates() {
  D=$(mktemp -d -p "$T"); mk_tree_world "$D"
  jq '.nodes.gsd.inputs = {rea: "rea"} | .nodes.rea.inputs = {gsd: "gsd", self: "rea"}' "$D/flake.lock" >"$D/l" && mv "$D/l" "$D/flake.lock"
  local rc
  timeout 20 $SPINE_BIN --flake "$D" status --tree >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -eq 0 ] || return 1
  timeout 20 $SPINE_BIN --flake "$D" status >/dev/null 2>&1
}
case_deep_chain_guard() {
  D=$(mktemp -d -p "$T"); mk_tree_world "$D"
  # 14-deep chain of distinct nodes: must terminate and exit 0
  jq 'reduce range(0;14) as $i (.; .nodes["c\($i)"] = {inputs: {("c\($i+1)"): "c\($i+1)"}})
      | .nodes.gsd.inputs = {c0: "c0"}' "$D/flake.lock" >"$D/l" && mv "$D/l" "$D/flake.lock"
  timeout 20 $SPINE_BIN --flake "$D" status --tree >/dev/null 2>&1
}
case_no_lock_error() {
  D=$(mktemp -d -p "$T"); mk_world "$D"; mk_lock_nospine "$D/flake.lock"; : >"$D/flake.nix"
  local err rc
  err=$($SPINE_BIN --flake "$D" status --tree 2>&1 >/dev/null) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] && echo "$err" | grep 'spine' >/dev/null || return 1
  rm -f "$D/flake.lock"
  $SPINE_BIN --flake "$D" status --tree >/dev/null 2>&1 && return 1
  return 0
}
case_tree_offline() {
  D=$(mktemp -d -p "$T"); mk_tree_world "$D"
  local out rc
  out=$(SPINE_GITHUB_BASE=$D/nonexistent $SPINE_BIN --flake "$D" status --tree 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] && echo "$out" | grep -E '^    shmulcode +[0-9a-f]{7} +[?]$' >/dev/null
}
case_help_mentions_tree() {
  $SPINE_BIN status --help | grep -- '--tree' >/dev/null && $SPINE_BIN --help | grep -- 'status --tree' >/dev/null
}

# No dependency table: the tree code (between the BEGIN/END tree markers) must not
# contain a line naming two pack names joined by a path separator or an arrow.
tree_gate() {
  local f=$1 names re
  names=$(sed -n 's/^PACK_INPUTS=(\(.*\))$/\1/p' "$SRC" | tr ' ' '|')
  re="($names)[[:space:]]*(/|->|=>)[[:space:]]*($names)"
  sed -n '/^# BEGIN tree/,/^# END tree/p' "$f" | grep -v '^ *#' | grep -E "$re" >/dev/null && return 1
  grep -q '^# BEGIN tree' "$f" && grep -q '^# END tree' "$f"
}
case_no_dependency_table() {
  tree_gate "$SRC" || return 1
  # planted-violation control
  local bad=$T/planted.sh
  { cat "$SRC"; printf '# BEGIN tree\nx="tshmux -> vigil-tmux"\n# END tree\n'; } >"$bad"
  ! tree_gate "$bad"
}

for c in $(declare -F | cut -d' ' -f3 | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
