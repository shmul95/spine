set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

case_platform_nixos() {
  [ "$(SPINE_PLATFORM=nixos $SPINE_BIN __platform-cmd)" = nixos-rebuild ]
}
case_platform_darwin() {
  [ "$(SPINE_PLATFORM=darwin $SPINE_BIN __platform-cmd)" = darwin-rebuild ]
}
case_platform_home_manager() {
  [ "$(SPINE_PLATFORM=home-manager $SPINE_BIN __platform-cmd)" = home-manager ]
}
case_platform_invalid() {
  local err rc
  err=$(SPINE_PLATFORM=bogus $SPINE_BIN __platform-cmd 2>&1 >/dev/null) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] && echo "$err" | grep -q 'nixos, darwin, home-manager'
}
case_help() {
  $SPINE_BIN --help | grep -q 'dev <name>' && $SPINE_BIN --help >/dev/null
}
case_cmd_help() {
  $SPINE_BIN gc --help | grep -q gc && $SPINE_BIN dev --help | grep -q dev && $SPINE_BIN test --help | grep -q test
}
case_unknown_command() {
  local rc
  $SPINE_BIN bogus >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -eq 2 ]
}

case_help_lists_status() {
  $SPINE_BIN --help | grep -E "^  status " >/dev/null
}
case_status_help() {
  $SPINE_BIN status --help | grep all-or-nothing >/dev/null
}
case_status_bogus_flag() {
  local rc
  $SPINE_BIN status --bogus >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -ne 0 ]
}

case_help_lists_switch() {
  $SPINE_BIN --help | grep -E "^  switch " >/dev/null
}
case_switch_help() {
  $SPINE_BIN switch --help | grep -q "Nothing is committed"
}

case_help_lists_update() {
  $SPINE_BIN --help | grep -E "^  update " >/dev/null
}
case_update_help() {
  $SPINE_BIN update --help | grep -q "nix flake update"
}

for c in $(declare -F | awk '{print $3}' | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
