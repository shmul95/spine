set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

export SPINE_HOME=$T/spinehome

setup_origin() {
  rm -rf "$T/origin.git" "$T/seed" "$SPINE_HOME" "$T/outside"
  git init -q --bare -b main "$T/origin.git"
  git init -q -b main "$T/seed"
  git -C "$T/seed" commit -q --allow-empty -m init
  git -C "$T/seed" remote add origin "$T/origin.git"
  git -C "$T/seed" push -q origin main
  mkdir -p "$SPINE_HOME"
}

clone() { git clone -q "$T/origin.git" "$SPINE_HOME/$1"; }

case_clean_pushed() {
  setup_origin; clone a
  local out rc
  out=$($SPINE_BIN gc 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] && [ ! -e "$SPINE_HOME/a" ] && echo "$out" | grep -q 'removed: a'
}
case_dirty() {
  setup_origin; clone a
  echo x >"$SPINE_HOME/a/new.txt"
  local out rc
  out=$($SPINE_BIN gc 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 1 ] && [ -d "$SPINE_HOME/a" ] && echo "$out" | grep -q 'uncommitted changes'
}
case_unpushed() {
  setup_origin; clone a
  git -C "$SPINE_HOME/a" commit -q --allow-empty -m local
  local out rc
  out=$($SPINE_BIN gc 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 1 ] && [ -d "$SPINE_HOME/a" ] && echo "$out" | grep -q 'unpushed commits'
}
case_local_branch_no_upstream() {
  setup_origin; clone a
  git -C "$SPINE_HOME/a" checkout -q -b feat
  git -C "$SPINE_HOME/a" commit -q --allow-empty -m feat
  local rc
  $SPINE_BIN gc >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -eq 1 ] && [ -d "$SPINE_HOME/a" ]
}
case_not_a_repo() {
  setup_origin; mkdir "$SPINE_HOME/plain"
  local out rc
  out=$($SPINE_BIN gc 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 1 ] && [ -d "$SPINE_HOME/plain" ] && echo "$out" | grep -q 'not a git repository'
}
case_mixed() {
  setup_origin; clone good; clone bad
  echo x >"$SPINE_HOME/bad/f"
  local rc
  $SPINE_BIN gc >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -eq 1 ] && [ ! -e "$SPINE_HOME/good" ] && [ -d "$SPINE_HOME/bad" ]
}
case_dry_run() {
  setup_origin; clone a
  local out rc
  out=$($SPINE_BIN gc --dry-run 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] && [ -d "$SPINE_HOME/a" ] && echo "$out" | grep -q '+ rm -rf'
}
case_bad_home() {
  setup_origin
  touch "$HOME/sentinel"
  local v rc
  for v in "" "/" "$HOME" "$HOME/" "$HOME/."; do
    SPINE_HOME=$v $SPINE_BIN gc >/dev/null 2>&1 && rc=0 || rc=$?
    [ "$rc" -ne 0 ] || { echo "accepted SPINE_HOME='$v'"; return 1; }
  done
  [ -e "$HOME/sentinel" ]
}
case_missing_home_dir() {
  local out rc
  out=$(SPINE_HOME=$T/does-not-exist $SPINE_BIN gc 2>&1) && rc=0 || rc=$?
  [ "$rc" -eq 0 ] && echo "$out" | grep -q 'nothing to clean'
}
case_symlink_escape() {
  setup_origin
  mkdir -p "$T/outside" && touch "$T/outside/file"
  ln -s "$T/outside" "$SPINE_HOME/evil"
  local rc
  $SPINE_BIN gc >/dev/null 2>&1 && rc=0 || rc=$?
  [ "$rc" -eq 1 ] && [ -e "$T/outside/file" ] && [ -L "$SPINE_HOME/evil" ]
}

for c in $(declare -F | awk '{print $3}' | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
