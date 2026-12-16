set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

export SPINE_HOME=$T/spinehome
export SPINE_PLATFORM=nixos
HF=$T/hostflake

setup() {
  rm -rf "$SPINE_HOME" "$HF" "$T/origin.git" "$T/seed" "$T/hostsorigin.git"
  : >"$STUB_LOG"
  mkdir -p "$HF"
  : >"$HF/flake.nix"
  echo '{}' >"$HF/flake.lock"
  git init -q --bare -b main "$T/origin.git"
  git init -q -b main "$T/seed"
  git -C "$T/seed" commit -q --allow-empty -m init
  git -C "$T/seed" remote add origin "$T/origin.git"
  git -C "$T/seed" push -q origin main
  cat >"$STUB_METADATA" <<EOF
{"locks":{"nodes":{
 "root":{"inputs":{"spine":"spine","djinn":"djinn_2","hosts":"hosts"}},
 "spine":{"original":{"type":"github","owner":"shmul95","repo":"spine"}},
 "djinn_2":{"original":{"type":"git","url":"file://$T/origin.git"}},
 "hosts":{"original":{"type":"github","owner":"shmul95","repo":"hosts"}}}}}
EOF
  cat >"$T/meta-nohosts.json" <<EOF
{"locks":{"nodes":{
 "root":{"inputs":{"spine":"spine","djinn":"djinn_2"}},
 "spine":{"original":{"type":"github","owner":"shmul95","repo":"spine"}},
 "djinn_2":{"original":{"type":"git","url":"file://$T/origin.git"}}}}}
EOF
}

case_dry_run_github() {
  setup
  local out
  out=$($SPINE_BIN --dry-run --flake "$HF" --host h1 dev spine 2>&1) || return 1
  echo "$out" | grep -q "git clone -- git@github.com:shmul95/spine.git $SPINE_HOME/spine" || return 1
  echo "$out" | grep -q "nixos-rebuild build --flake path:$HF#h1 --override-input spine path:$SPINE_HOME/spine --no-write-lock-file" || return 1
  [ ! -e "$SPINE_HOME" ]
}
case_real_clone_reuse() {
  setup
  $SPINE_BIN --flake "$HF" --host h1 dev djinn >/dev/null 2>&1 || return 1
  [ -d "$SPINE_HOME/djinn/.git" ] || return 1
  git -C "$SPINE_HOME/djinn" commit -q --allow-empty -m marker
  local head
  head=$(git -C "$SPINE_HOME/djinn" rev-parse HEAD)
  $SPINE_BIN --flake "$HF" --host h1 dev djinn >/dev/null 2>&1 || return 1
  [ "$(git -C "$SPINE_HOME/djinn" rev-parse HEAD)" = "$head" ] || return 1
  [ "$(grep -c '^nixos-rebuild build .*--override-input djinn path:' "$STUB_LOG")" -eq 2 ]
}
case_unknown_name() {
  setup
  local err rc
  err=$($SPINE_BIN --flake "$HF" --host h1 dev nope 2>&1 >/dev/null) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] || return 1
  echo "$err" | grep -q spine && echo "$err" | grep -q djinn && echo "$err" | grep -q hosts || return 1
  [ ! -e "$SPINE_HOME" ]
}
case_activate() {
  setup
  $SPINE_BIN --flake "$HF" --host h1 dev --activate djinn >/dev/null 2>&1 || return 1
  grep -q '^nixos-rebuild test .*--sudo' "$STUB_LOG"
}
case_hosts_name() {
  setup
  git init -q -b main "$HF"
  git -C "$HF" remote add origin "file://$T/hostsorigin.git"
  cp "$T/meta-nohosts.json" "$STUB_METADATA"
  local out
  out=$($SPINE_BIN --dry-run --flake "$HF" --host h1 dev hosts 2>&1) || return 1
  echo "$out" | grep -q "git clone -- file://$T/hostsorigin.git $SPINE_HOME/hosts" || return 1
  echo "$out" | grep -q "nixos-rebuild build --flake path:$SPINE_HOME/hosts#h1" || return 1
  echo "$out" | grep -q -- '--override-input' && return 1
  # fallback: no origin remote
  git -C "$HF" remote remove origin
  out=$($SPINE_BIN --dry-run --flake "$HF" --host h1 dev hosts 2>&1) || return 1
  echo "$out" | grep -q 'git clone -- git@github.com:shmul95/hosts.git'
}
case_activate_home_manager() {
  setup
  SPINE_PLATFORM=home-manager $SPINE_BIN --flake "$HF" --host h1 dev --activate djinn >/dev/null 2>&1 || return 1
  grep -q '^home-manager build .*--override-input djinn path:.* -o ' "$STUB_LOG" || return 1
  [ "$(grep -c '^ACTIVATE' "$STUB_LOG")" -eq 1 ] || return 1
  local err rc
  err=$(SPINE_PLATFORM=darwin $SPINE_BIN --flake "$HF" --host h1 dev --activate djinn 2>&1 >/dev/null) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] && echo "$err" | grep -q 'no test mode'
}
case_platforms() {
  setup
  SPINE_PLATFORM=home-manager $SPINE_BIN --flake "$HF" --host h1 dev djinn >/dev/null 2>&1 || return 1
  grep -q '^home-manager build ' "$STUB_LOG" || return 1
  SPINE_PLATFORM=darwin $SPINE_BIN --flake "$HF" --host h1 dev djinn >/dev/null 2>&1 || return 1
  grep -q '^darwin-rebuild build ' "$STUB_LOG"
}
case_lock_untouched() {
  setup
  local before after
  before=$(sha256sum "$HF/flake.lock")
  $SPINE_BIN --flake "$HF" --host h1 dev djinn >/dev/null 2>&1 || return 1
  after=$(sha256sum "$HF/flake.lock")
  [ "$before" = "$after" ] && grep -q -- '--no-write-lock-file' "$STUB_LOG"
}
case_missing_name_arg() {
  setup
  local out rc
  out=$($SPINE_BIN --flake "$HF" --host h1 dev 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 2 ] && echo "$out" | grep -q Usage
}
case_name_validation() {
  setup
  local n rc
  for n in "a/b" ".." "../x" "-x" "a..b"; do
    $SPINE_BIN --flake "$HF" --host h1 dev -- "$n" >/dev/null 2>&1 && rc=0 || rc=$?
    [ "$rc" -ne 0 ] || { echo "accepted '$n'"; return 1; }
  done
  [ ! -e "$SPINE_HOME" ] && [ ! -e "$T/x" ]
}

for c in $(declare -F | awk '{print $3}' | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
