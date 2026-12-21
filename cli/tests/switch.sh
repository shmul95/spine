set -u

fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=$((fails + 1)); }

# shellcheck disable=SC1091
. "$(dirname "$0")/_fixture.sh"

setup() {
  D=$(mktemp -d -p "$T")
  mk_hosts_clone "$D"
  : >"$STUB_LOG"
  unset SPINE_HOST
}

# sw PLAT: run switch against the flake dir, from an unrelated cwd.
sw() {
  (cd "$D" && SPINE_PLATFORM=$1 $SPINE_BIN --flake "$H" --host testhost switch) >/dev/null
}

check() { setup; sw "$1" && [ "$(cat "$STUB_LOG")" = "${2//@H@/$H}" ]; }

case_nixos() { check nixos "nixos-rebuild switch --refresh --flake git+ssh://git@github.com/shmul95/hosts.git#testhost --sudo"; }
case_darwin() { check darwin "darwin-rebuild switch --refresh --flake git+ssh://git@github.com/shmul95/hosts.git#testhost"; }
case_home_manager() { check home-manager "home-manager switch --refresh --flake git+ssh://git@github.com/shmul95/hosts.git#testhost"; }
case_dirty_tree_ok() { setup; echo x >"$H/untracked"; sw nixos; }
case_unknown_arg_rejected() { setup; ! $SPINE_BIN --flake "$H" switch --bogus 2>/dev/null; }

for c in $(declare -F | awk '{print $3}' | grep '^case_'); do
  if "$c"; then ok "$c"; else bad "$c"; fi
done
[ "$fails" -eq 0 ]
