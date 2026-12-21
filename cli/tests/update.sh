set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

# shellcheck disable=SC1091
. "$(dirname "$0")/_fixture.sh"

OLD_GSD=$(rev40 a)
NEW_GSD=$(rev40 b)
OLD_SP=$(rev40 c)
NEW_SP=$(rev40 d)

# setup: hosts clone with a committed, pushed flake.lock (spine + gsd/rea/shmulcode).
setup() {
  D=$(mktemp -d -p "$T")
  mk_hosts_clone "$D"
  mk_lock "$H/flake.lock" "$OLD_GSD" "$(rev40 e)" "$(rev40 f)"
  jq --arg v "$OLD_SP" '.nodes.spine.locked = {type: "github", owner: "shmul95", repo: "spine", rev: $v}' "$H/flake.lock" >"$D/l" && mv "$D/l" "$H/flake.lock"
  git -C "$H" add flake.lock
  git -C "$H" commit -q -m lock
  git -C "$H" push -q origin main
  mk_nix_stub "$D/stubs"
  : >"$STUB_LOG"
  unset SPINE_HOST STUB_NIX_FAIL STUB_NEW_GSD STUB_NEW_SPINE
}

# up ARGS...: run update, capture OUT ERR RC.
up() {
  OUT=$(PATH=$D/stubs:$PATH SPINE_PLATFORM=nixos $SPINE_BIN --flake "$H" --host testhost update "$@" 2>"$D/err") && RC=0 || RC=$?
  ERR=$(cat "$D/err")
}

case_argv_exact() {
  setup
  up
  [ "$RC" -eq 0 ] && [ "$(cat "$STUB_LOG")" = "nix flake update --flake $H" ]
}
case_summary_old_new() {
  setup
  export STUB_NEW_GSD=$NEW_GSD STUB_NEW_SPINE=$NEW_SP
  up
  [ "$RC" -eq 0 ] &&
    echo "$OUT" | grep -qx "spine: ${OLD_SP:0:12} -> ${NEW_SP:0:12}" &&
    echo "$OUT" | grep -qx "gsd: ${OLD_GSD:0:12} -> ${NEW_GSD:0:12}" &&
    ! echo "$OUT" | grep -q '^rea:'
}
case_commits_only_lock_and_pushes() {
  setup
  export STUB_NEW_GSD=$NEW_GSD
  echo wip >"$H/other.txt"
  local n
  n=$(git -C "$H" log --oneline | wc -l)
  up
  [ "$RC" -eq 0 ] &&
    [ "$(git -C "$H" log --oneline | wc -l)" = "$((n + 1))" ] &&
    [ "$(git -C "$H" log -1 --format=%s)" = "chore: update flake.lock" ] &&
    [ "$(git -C "$H" show --name-only --format= HEAD)" = flake.lock ] &&
    [ "$(git -C "$H" status --porcelain)" = "?? other.txt" ] &&
    [ "$(git -C "$H" rev-list --count HEAD --not --remotes)" = 0 ]
}
case_no_push_leaves_lock() {
  setup
  export STUB_NEW_GSD=$NEW_GSD
  up --no-push
  [ "$RC" -eq 0 ] && [ "$(git -C "$H" status --porcelain)" = " M flake.lock" ]
}
case_already_up_to_date() {
  setup
  up
  [ "$RC" -eq 0 ] && echo "$OUT" | grep -qx 'already up to date' && ! echo "$OUT" | grep -q -- '->'
}
case_dry_run_prints_and_keeps_lock() {
  setup
  export STUB_NEW_GSD=$NEW_GSD
  local before after
  before=$(sha256sum "$H/flake.lock")
  up --dry-run
  after=$(sha256sum "$H/flake.lock")
  [ "$RC" -eq 0 ] && [ "$before" = "$after" ] && echo "$OUT" | grep -q '^+ nix flake update' && [ ! -s "$STUB_LOG" ]
}
case_nix_failure_propagates_lock_untouched() {
  setup
  export STUB_NIX_FAIL=1 STUB_NEW_GSD=$NEW_GSD
  local before after
  before=$(sha256sum "$H/flake.lock")
  up
  after=$(sha256sum "$H/flake.lock")
  [ "$RC" -ne 0 ] && [ "$before" = "$after" ]
}
case_unknown_arg_rejected() {
  setup
  up --bogus
  [ "$RC" -ne 0 ] && [ ! -s "$STUB_LOG" ]
}
case_repo_alias() {
  setup
  OUT=$(PATH=$D/stubs:$PATH $SPINE_BIN --host testhost update --repo "$H" 2>&1) && RC=0 || RC=$?
  [ "$RC" -eq 0 ] && grep -qx "nix flake update --flake $H" "$STUB_LOG"
}
case_pkgs_passed_through() {
  setup
  up gsd rea
  [ "$RC" -eq 0 ] && [ "$(cat "$STUB_LOG")" = "nix flake update gsd rea --flake $H" ]
}
case_gate_clean() {
  gate_clean "$SPINE_SH"
}

for c in $(declare -F | cut -d' ' -f3 | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
