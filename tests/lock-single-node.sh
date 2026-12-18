#!/usr/bin/env bash
# Assert a flake.lock has exactly ONE node whose key starts with a prefix
# (TREE-06: one shared shmulsidian-pack copy).
#   lock-single-node.sh check <lock> <prefix>
#   lock-single-node.sh selftest
set -euo pipefail

check() {
  local lock=$1 prefix=$2 n
  n=$(jq --arg p "$prefix" '[.nodes | keys[] | select(startswith($p))] | length' "$lock")
  if [ "$n" -ne 1 ]; then
    echo "FAIL: expected exactly 1 node starting with '$prefix' in $lock, found $n:" >&2
    jq -r --arg p "$prefix" '.nodes | keys[] | select(startswith($p))' "$lock" >&2
    return 1
  fi
  echo "ok: exactly one '$prefix' node in $lock"
}

selftest() {
  local d; d=$(mktemp -d)
  trap 'rm -rf "$d"' RETURN
  echo '{"nodes":{"root":{},"shmulsidian-pack":{}}}' > "$d/one.json"
  echo '{"nodes":{"root":{},"shmulsidian-pack":{},"shmulsidian-pack_2":{}}}' > "$d/two.json"
  echo '{"nodes":{"root":{},"nixpkgs":{}}}' > "$d/none.json"
  check "$d/one.json" shmulsidian-pack >/dev/null || { echo "selftest: one-node fixture must pass" >&2; return 1; }
  if check "$d/two.json" shmulsidian-pack >/dev/null 2>&1; then echo "selftest: two-node fixture must fail" >&2; return 1; fi
  if check "$d/none.json" shmulsidian-pack >/dev/null 2>&1; then echo "selftest: zero-node fixture must fail" >&2; return 1; fi
  echo "ok: lock-single-node selftest (1 pass, 2 controls fail as required)"
}

case "${1:-}" in
  check) [ $# -eq 3 ] || { echo "usage: $0 check <lock> <prefix>" >&2; exit 2; }; check "$2" "$3" ;;
  selftest) selftest ;;
  *) echo "usage: $0 check <lock> <prefix> | selftest" >&2; exit 2 ;;
esac
