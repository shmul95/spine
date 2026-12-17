set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

# shellcheck disable=SC1091
. "$(dirname "$0")/_fixture.sh"

# setup_all: 3 remotes + lock whose locked revs equal the remote heads.
setup_all() {
  D=$(mktemp -d -p "$T")
  mk_world "$D"
  mk_remote gsd
  mk_remote rea nixos-unstable
  mk_remote shmulcode
  mk_lock "$D/flake.lock" "$(remote_rev gsd main)" "$(remote_rev rea nixos-unstable)" "$(remote_rev shmulcode main)"
  : >"$D/flake.nix"
}

case_all_ok() {
  setup_all
  local out rc
  out=$($SPINE_BIN --flake "$D" status 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] || return 1
  echo "$out" | grep -E '^gsd +.* ok$' >/dev/null || return 1
  echo "$out" | grep -E '^shmulcode +.* ok$' >/dev/null || return 1
  [ "$($SPINE_BIN --flake "$D" status --short)" = "spine: ok" ]
}
case_branch_ref_not_permanently_behind() {
  setup_all
  # rea tracks nixos-unstable whose head differs from remote HEAD (main)
  [ "$(remote_rev rea main)" != "$(remote_rev rea nixos-unstable)" ] || return 1
  $SPINE_BIN --flake "$D" status | grep -E '^rea +.* ok$' >/dev/null
}
case_behind() {
  setup_all
  advance_remote gsd main
  local out rc
  out=$($SPINE_BIN --flake "$D" status 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] || return 1
  echo "$out" | grep -E '^gsd +.* behind$' >/dev/null || return 1
  echo "$out" | grep -E '^rea +.* ok$' >/dev/null || return 1
  [ "$($SPINE_BIN --flake "$D" status --short)" = "spine: 1 behind" ]
}
case_offline() {
  setup_all
  local out rc
  out=$(SPINE_GITHUB_BASE=$D/nonexistent $SPINE_BIN --flake "$D" status 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] || return 1
  echo "$out" | grep -E '^gsd +.* [?]$' >/dev/null || return 1
  [ "$(SPINE_GITHUB_BASE=$D/nonexistent $SPINE_BIN --flake "$D" status --short)" = "spine: ?" ]
}
case_rows_follows_nixpkgs() {
  setup_all
  local out n
  out=$($SPINE_BIN --flake "$D" status)
  n=$(echo "$out" | grep -cE '^(gsd|rea|shmulcode) ') || true
  [ "$n" -eq 3 ] || return 1
  ! echo "$out" | grep -E '^(nixpkgs|gsd0)' >/dev/null
}
case_tag_column() {
  setup_all
  $SPINE_BIN --flake "$D" status | grep -E '^gsd .*v1[.]0[.]0' >/dev/null
}
case_reminder_text() {
  setup_all
  local out
  out=$($SPINE_BIN --flake "$D" status)
  echo "$out" | grep 'all-or-nothing' >/dev/null && echo "$out" | grep 'pin' >/dev/null &&
    ! $SPINE_BIN --flake "$D" status --short | grep 'all-or-nothing' >/dev/null
}
case_short_one_line() {
  setup_all
  [ "$($SPINE_BIN --flake "$D" status --short | wc -l)" -eq 1 ]
}
case_old_spine_lock() {
  D=$(mktemp -d -p "$T")
  mk_world "$D"
  mk_remote shmulvim
  mk_lock_old "$D/flake.lock" "$(remote_rev shmulvim main)"
  : >"$D/flake.nix"
  local out rc
  out=$($SPINE_BIN --flake "$D" status 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] || return 1
  echo "$out" | grep -E '^shmulvim +.* ok$' >/dev/null || return 1
  ! echo "$out" | grep -E '^(gsd|rea|shmulcode|nixpkgs) ' >/dev/null
}
case_system_line() {
  setup_all
  mkdir "$D/sys"
  echo abc123 >"$D/sys/configuration-revision"
  SPINE_CURRENT_SYSTEM=$D/sys $SPINE_BIN --flake "$D" status | grep -E '^system: abc123$' >/dev/null || return 1
  [ "$(SPINE_CURRENT_SYSTEM=$D/sys $SPINE_BIN --flake "$D" status --short)" = "spine: ok" ] || return 1
  ! SPINE_CURRENT_SYSTEM=$D/none $SPINE_BIN --flake "$D" status | grep '^system:' >/dev/null
}
case_negative_no_spine() {
  D=$(mktemp -d -p "$T")
  mk_world "$D"
  mk_lock_nospine "$D/flake.lock"
  : >"$D/flake.nix"
  local err rc
  err=$($SPINE_BIN --flake "$D" status 2>&1 >/dev/null) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] && echo "$err" | grep 'spine' >/dev/null
}

for c in $(declare -F | cut -d' ' -f3 | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
