set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

export SPINE_HOME=$T/spinehome
export SPINE_PLATFORM=nixos
HF=$T/hostflake

setup() {
  rm -rf "$HF" "$T/clone"
  : >"$STUB_LOG"
  rm -f "$STUB_BUILD_FAIL_FILE"
  mkdir -p "$HF" "$T/clone"
  : >"$HF/flake.nix"
  echo '{}' >"$HF/flake.lock"
  # A sudo stub that records any direct use: spine must never call it.
  # shellcheck disable=SC2016
  printf '#!%s\necho "sudo $*" >> "$STUB_LOG"\n' "$BASH" >"$T/stubs/sudo"
  chmod +x "$T/stubs/sudo"
}

case_nixos() {
  setup
  $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1 || return 1
  [ "$(cat "$STUB_LOG")" = "nixos-rebuild test --flake path:$HF#h1 --sudo --no-write-lock-file" ]
}
case_dirty_tree() {
  setup
  git init -q -b main "$HF"
  echo dirty >"$HF/untracked.txt"
  $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1 || return 1
  grep -q 'path:' "$STUB_LOG" && ! grep -q 'git+file' "$STUB_LOG"
}
case_home_manager() {
  setup
  SPINE_PLATFORM=home-manager $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1 || return 1
  grep -q "^home-manager build --flake path:$HF#h1 .* -o " "$STUB_LOG" || return 1
  [ "$(grep -c '^ACTIVATE' "$STUB_LOG")" -eq 1 ] || return 1
  # failing build: no activation, non-zero exit
  : >"$STUB_LOG"
  touch "$STUB_BUILD_FAIL_FILE"
  local rc
  SPINE_PLATFORM=home-manager $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -ne 0 ] && ! grep -q '^ACTIVATE' "$STUB_LOG"
}
case_darwin() {
  setup
  local err rc
  err=$(SPINE_PLATFORM=darwin $SPINE_BIN --flake "$HF" --host h1 test 2>&1 >/dev/null) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] || return 1
  echo "$err" | grep -q 'no test mode' && echo "$err" | grep -q 'spine dev' || return 1
  ! grep -q '^darwin-rebuild' "$STUB_LOG"
}
case_override_pair() {
  setup
  $SPINE_BIN --flake "$HF" --host h1 test --override-input djinn "$T/clone" >/dev/null 2>&1 || return 1
  grep -q -- "--override-input djinn path:$T/clone" "$STUB_LOG" || return 1
  local rc
  $SPINE_BIN --flake "$HF" --host h1 test --override-input djinn >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -eq 2 ]
}
case_dry_run() {
  setup
  local out
  out=$($SPINE_BIN --dry-run --flake "$HF" --host h1 test 2>&1) || return 1
  echo "$out" | grep -q '^+ nixos-rebuild test' && [ ! -s "$STUB_LOG" ]
}
case_no_sudo_binary() {
  setup
  SPINE_PLATFORM=home-manager $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1 || return 1
  SPINE_PLATFORM=darwin $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1
  $SPINE_BIN --flake "$HF" --host h1 test >/dev/null 2>&1 || return 1
  ! grep -q '^sudo' "$STUB_LOG" && ! grep -q ' switch' "$STUB_LOG"
}
case_help() {
  local out
  out=$($SPINE_BIN test --help) || return 1
  echo "$out" | grep -q nixos && echo "$out" | grep -q home-manager && echo "$out" | grep -q darwin
}

for c in $(declare -F | awk '{print $3}' | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
