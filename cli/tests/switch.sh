set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

# shellcheck disable=SC1091
. "$(dirname "$0")/_fixture.sh"

REPO_SH=${SPINE_SH:?}

setup() {
  D=$(mktemp -d -p "$T")
  mk_hosts_clone "$D"
  : >"$STUB_LOG"
  unset SPINE_HOST
}

# sw ARGS...: run switch in the clone, capture OUT ERR RC.
sw() {
  OUT=$(SPINE_PLATFORM=${PLAT:-nixos} $SPINE_BIN --flake "$H" --host testhost switch "$@" 2>"$D/err") && RC=0 || RC=$?
  ERR=$(cat "$D/err")
}

# clean_check PLAT EXPECTED_ARGV: shared by the platform cases and the negative control.
clean_check() {
  local plat=$1 want=$2 head exp
  setup
  PLAT=$plat sw
  [ "$RC" -eq 0 ] || return 1
  head=$(git -C "$H" rev-parse HEAD)
  exp=$head
  want=${want//@HEAD@/$head}
  [ -n "${STUB_FORCE_REMOTE_MISMATCH:-}" ] && exp=$(printf '%040d' 1)
  echo "$OUT" | grep -qx "commit: $exp" || return 1
  [ "$(cat "$STUB_LOG")" = "$want" ]
}

case_nixos() {
  clean_check nixos "nixos-rebuild switch --flake git+ssh://git@github.com/shmul95/hosts?rev=@HEAD@#testhost --sudo"
}
case_darwin() {
  clean_check darwin "darwin-rebuild switch --flake git+ssh://git@github.com/shmul95/hosts?rev=@HEAD@#testhost"
}
case_home_manager() {
  clean_check home-manager "home-manager switch --flake git+ssh://git@github.com/shmul95/hosts?rev=@HEAD@#testhost"
}
case_negative_control_commit_assertion_live() {
  ! STUB_FORCE_REMOTE_MISMATCH=1 clean_check nixos "nixos-rebuild switch --flake git+ssh://git@github.com/shmul95/hosts?rev=@HEAD@#testhost --sudo"
}

# refuse HINT: assert exit 1, no rebuild line, and (when HINT) 'commit' in stderr.
refuse() {
  [ "$RC" -eq 1 ] || return 1
  ! grep -qE '^(nixos-rebuild|darwin-rebuild|home-manager) ' "$STUB_LOG" || return 1
  [ -z "$1" ] || echo "$ERR" | grep -q commit
}
case_refuse_modified() {
  setup
  echo x >>"$H/flake.nix"
  sw
  refuse hint
}
case_refuse_untracked() {
  setup
  echo x >"$H/new.txt"
  sw
  refuse hint
}
case_refuse_unpushed() {
  setup
  git -C "$H" commit -q --allow-empty -m local
  sw
  refuse hint
}
case_refuse_non_git() {
  setup
  local n=$D/plain
  mkdir -p "$n"
  echo '{}' >"$n/flake.nix"
  OUT=$(SPINE_PLATFORM=nixos $SPINE_BIN --flake "$n" --host testhost switch 2>"$D/err") && RC=0 || RC=$?
  ERR=$(cat "$D/err")
  refuse ""
}
case_refuse_remote_advanced() {
  setup
  git clone -q "$HB" "$D/other"
  git -C "$D/other" commit -q --allow-empty -m other
  git -C "$D/other" push -q origin main
  sw
  refuse "" && echo "$ERR" | grep -q '!='
}
case_refuse_no_origin() {
  setup
  git -C "$H" remote remove origin
  sw
  refuse ""
}
case_refuse_non_github_origin() {
  setup
  git -C "$H" remote set-url origin https://example.invalid/o/r.git
  sw
  [ "$RC" -eq 1 ] || return 1
  echo "$ERR" | grep -qi github
}
case_refuse_detached() {
  setup
  git -C "$H" checkout -q --detach
  sw
  refuse ""
}
case_https_origin_parsed() {
  setup
  git -C "$H" remote set-url origin https://github.com/shmul95/hosts
  git config --global --get-all x >/dev/null 2>&1 || true
  # https origin: rewrite to the bare repo for ls-remote only.
  export GIT_CONFIG_COUNT=3
  export GIT_CONFIG_KEY_2="url.file://$D/gh/.insteadOf"
  export GIT_CONFIG_VALUE_2="https://github.com/"
  git -C "$H" update-ref refs/remotes/origin/main HEAD
  sw
  [ "$RC" -eq 0 ] && grep -q "git+ssh://git@github.com/shmul95/hosts?rev=.*#testhost" "$STUB_LOG"
}

case_local_dirty() {
  setup
  echo x >>"$H/flake.nix"
  PLAT=nixos sw --local
  [ "$RC" -eq 0 ] || return 1
  [ "$(cat "$STUB_LOG")" = "nixos-rebuild switch --flake path:$(realpath "$H")#testhost --no-write-lock-file --sudo" ]
}
case_local_no_ls_remote_non_git() {
  setup
  local n=$D/plain
  mkdir -p "$n"
  echo '{}' >"$n/flake.nix"
  SPINE_PLATFORM=home-manager $SPINE_BIN --flake "$n" --host testhost switch --local >/dev/null 2>&1 || return 1
  ! grep -q -e '--refresh' "$STUB_LOG"
}
case_host_env_and_flag() {
  setup
  OUT=$(SPINE_PLATFORM=darwin SPINE_HOST=fromenv $SPINE_BIN --flake "$H" switch 2>&1) || return 1
  grep -q '#fromenv ' "$STUB_LOG" || return 1
  : >"$STUB_LOG"
  SPINE_PLATFORM=darwin SPINE_HOST=fromenv $SPINE_BIN --flake "$H" --host flagged switch >/dev/null 2>&1 || return 1
  grep -q '#flagged ' "$STUB_LOG"
}
case_owner_repo_injection_refused() {
  setup
  git -C "$H" remote set-url origin 'git@github.com:sh;mul/hosts.git'
  git -C "$H" update-ref refs/remotes/origin/main HEAD
  sw
  [ "$RC" -eq 1 ] || return 1
  ! grep -qE '^(nixos-rebuild|darwin-rebuild|home-manager) ' "$STUB_LOG"
}

case_gate_on_spine() {
  gate_clean "$REPO_SH"
}
case_gate_negative_controls() {
  local f="$T/gate.sh" l
  for l in 'sudo x' 'sed -i s/a/b/ f' 'awk 1 f' 'git commit -m x' 'git add f' 'git push'; do
    printf '%s\n' "$l" >"$f"
    gate_clean "$f" && return 1
  done
  printf '%s\n' 'extra+=(--sudo)' >"$f"
  gate_clean "$f"
}

for c in $(declare -F | cut -d' ' -f3 | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
