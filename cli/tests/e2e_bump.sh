# SIMULATED upstream bump: bare repos under $SPINE_GITHUB_BASE stand in for
# GitHub and a stub `nix` rewrites flake.lock. No real network, no real nix
# resolution. The true end-to-end happens at the user's first real cycle.
set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

# shellcheck disable=SC1091
. "$(dirname "$0")/_fixture.sh"

# setup: fake remotes + a pushed hosts clone locked at the current remote revs.
setup() {
  D=$(mktemp -d -p "$T")
  mk_world "$D/w"
  mk_remote gsd
  mk_remote rea nixos-unstable
  mk_remote shmulcode
  mk_hosts_clone "$D/h"
  mk_lock "$H/flake.lock" "$(remote_rev gsd main)" "$(remote_rev rea nixos-unstable)" "$(remote_rev shmulcode main)"
  jq --arg v "$(rev40 c)" '.nodes.spine.locked = {type: "github", owner: "shmul95", repo: "spine", rev: $v}' "$H/flake.lock" >"$D/l" && mv "$D/l" "$H/flake.lock"
  git -C "$H" add flake.lock
  git -C "$H" commit -q -m lock
  git -C "$H" push -q origin main
  mk_nix_stub "$D/stubs"
  : >"$STUB_LOG"
  unset STUB_NIX_FAIL STUB_NEW_GSD STUB_NEW_SPINE
}
sp() { PATH=$D/stubs:$PATH SPINE_PLATFORM=nixos $SPINE_BIN --flake "$H" --host testhost "$@"; }

case_bump_behind_then_update_then_ok() {
  setup
  sp status | grep -E '^gsd +.* ok$' >/dev/null || return 1
  local old new out
  old=$(remote_rev gsd main)
  advance_remote gsd main
  new=$(remote_rev gsd main)
  sp status | grep -E '^gsd +.* behind$' >/dev/null || return 1
  [ "$(sp status --short)" = "spine: 1 behind" ] || return 1
  export STUB_NEW_GSD=$new
  out=$(sp update) || return 1
  echo "$out" | grep -qx "gsd: ${old:0:12} -> ${new:0:12}" || return 1
  sp status | grep -E '^gsd +.* ok$' >/dev/null || return 1
  [ "$(sp status --short)" = "spine: ok" ]
}
case_no_bump_stays_ok() {
  setup
  local out
  out=$(sp update) || return 1
  echo "$out" | grep -qx 'already up to date' &&
    [ "$(sp status --short)" = "spine: ok" ] &&
    [ -z "$(git -C "$H" status --porcelain)" ]
}
case_nix_failure_leaves_lock_and_behind() {
  setup
  advance_remote gsd main
  STUB_NEW_GSD=$(remote_rev gsd main)
  export STUB_NIX_FAIL=1 STUB_NEW_GSD
  local before after rc
  before=$(sha256sum "$H/flake.lock")
  sp update >/dev/null 2>&1 && rc=0 || rc=$?
  after=$(sha256sum "$H/flake.lock")
  [ "$rc" -ne 0 ] && [ "$before" = "$after" ] && sp status | grep -E '^gsd +.* behind$' >/dev/null
}

for c in $(declare -F | cut -d' ' -f3 | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
