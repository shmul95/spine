# Test harness: run.sh <tests-dir>; env SPINE_SH = path to spine.sh.
# Offline, sudo-free: platform commands and nix are stubs.
set -u
DIR=${1:?tests dir}
: "${SPINE_SH:?SPINE_SH}"

T=$(mktemp -d)
export T
export HOME=$T/home
mkdir -p "$HOME" "$T/stubs"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
export SPINE_BIN="bash -euo pipefail $SPINE_SH"
export STUB_BASH=$BASH
export STUB_LOG=$T/stub.log
export STUB_METADATA=$T/metadata.json
export STUB_BUILD_FAIL_FILE=$T/build-fails

for s in nixos-rebuild darwin-rebuild home-manager nix; do
  { echo "#!$BASH"; cat <<'EOF'
name=$(basename "$0")
echo "$name $*" >> "$STUB_LOG"
if [ "$name" = nix ] && [ "${1:-}" = flake ] && [ "${2:-}" = metadata ]; then
  cat "$STUB_METADATA"
  exit 0
fi
if [ "$name" = home-manager ] && [ "${1:-}" = build ]; then
  [ -e "$STUB_BUILD_FAIL_FILE" ] && exit 1
  while [ $# -gt 0 ]; do
    if [ "$1" = -o ]; then
      mkdir -p "$2"
      printf '#!%s\necho ACTIVATE >> "$STUB_LOG"\n' "$STUB_BASH" > "$2/activate"
      chmod +x "$2/activate"
    fi
    shift
  done
fi
exit 0
EOF
  } >"$T/stubs/$s"
  chmod +x "$T/stubs/$s"
done
export PATH=$T/stubs:$PATH

fail=0
for f in "$DIR"/[a-z]*.sh; do
  [ "$(basename "$f")" = run.sh ] && continue
  : >"$STUB_LOG"
  rm -f "$STUB_BUILD_FAIL_FILE"
  if bash "$f"; then
    echo "PASS: $(basename "$f")"
  else
    echo "FAIL: $(basename "$f")"
    fail=1
  fi
done
exit $fail
