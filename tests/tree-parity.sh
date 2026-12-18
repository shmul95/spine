#!/usr/bin/env bash
# tree-parity.sh: prove that a restructure leaves the hosts system closure alone.
#
#   capture <hosts-flake-dir> <out-dir> [--override-input NAME=REF ...]
#   compare <dirA> <dirB>
#   selftest
#
# compare works on the per-name map `name -> drvPath`: a name whose drvPath
# differs (even only by its store hash) is CHANGED. Expected differences are
# the committed file tests/tree-parity.allow next to this script and nothing
# else: there is no CLI or environment override.
set -euo pipefail
export LC_ALL=C

SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ALLOW_FILE="$SELF_DIR/tree-parity.allow"

usage() {
  cat >&2 <<'EOF'
usage:
  tree-parity.sh capture <hosts-flake-dir> <out-dir> [--override-input NAME=REF ...]
  tree-parity.sh compare <dirA> <dirB>
  tree-parity.sh selftest
compare accepts no other arguments: the allow-list is tests/tree-parity.allow.
EOF
  exit 2
}

die() { echo "tree-parity: $*" >&2; exit 1; }

# ---------------------------------------------------------------- capture
cmd_capture() {
  [ $# -ge 2 ] || usage
  local flake=$1 out=$2
  shift 2
  local -a ov=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --override-input) [ $# -ge 2 ] || usage; ov+=(--override-input "${2%%=*}" "${2#*=}"); shift 2 ;;
      *) usage ;;
    esac
  done
  mkdir -p "$out"
  out=$(cd "$out" && pwd -P)
  case "$out" in
    "$HOME"/shmulsidian|"$HOME"/shmulsidian/*) die "refusing out-dir under the vault: $out" ;;
  esac
  flake=$(cd "$flake" && pwd -P)
  local ref="path:$flake"
  local nixopts=(--offline --no-update-lock-file)
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' RETURN

  # (a) toplevel drvPath
  nix eval "${nixopts[@]}" "${ov[@]}" --raw \
    "$ref#nixosConfigurations.nixos.config.system.build.toplevel.drvPath" >"$out/drvpath"
  [ -s "$out/drvpath" ] || die "empty drvpath"

  # (b) recursive derivation show
  nix derivation show --recursive "$(cat "$out/drvpath")" >"$out/drv-show.json"
  [ -s "$out/drv-show.json" ] || die "empty drv-show.json"
  local ver; ver=$(jq -r '.version // "none"' "$out/drv-show.json")
  [ "$ver" = 4 ] || die "unexpected nix derivation show version: $ver (expected 4)"

  # (c) name -> drvPath map
  jq -r '.derivations | keys[]' "$out/drv-show.json" >"$tmp/keys"
  [ -s "$tmp/keys" ] || die "no derivations"
  sed -E 's|^([a-z0-9]{32})-(.*)$|\2\t/nix/store/\1-\2|' "$tmp/keys" | sort -u >"$out/drv-map.tsv"
  [ -s "$out/drv-map.tsv" ] || die "empty drv-map"

  # (d) edges (full store paths)
  jq -r '.derivations | to_entries[] | .key as $p | (.value.inputs.drvs // {}) | keys[] | ["/nix/store/" + $p, "/nix/store/" + .] | @tsv' \
    "$out/drv-show.json" >"$tmp/edges"
  sort -u "$tmp/edges" >"$out/drv-edges.tsv"

  # (e) hash-stripped per-derivation digests
  jq -r '
    def strip: gsub("/nix/store/[a-z0-9]{32}-"; "@S/") | gsub("[a-z0-9]{32}-"; "@H-")
      | gsub("-[0-9a-f]{40}(?![0-9a-f])"; "-@REV");
    def norm:
        (if .inputs.drvs then .inputs.drvs |= (to_entries | map({k: (.key | strip), v: .value}) | sort_by(.k)) else . end)
      | (if .inputs.srcs then .inputs.srcs |= (map(strip) | sort) else . end);
    .derivations | to_entries[]
    | ["/nix/store/" + .key, (.value | norm | tojson | strip)] | @tsv' \
    "$out/drv-show.json" >"$tmp/stripped-json"
  [ -s "$tmp/stripped-json" ] || die "empty stripped json"
  : >"$tmp/stripped"
  local p j
  while IFS=$'\t' read -r p j; do
    printf '%s\t%s\n' "$p" "$(printf '%s' "$j" | sha256sum | cut -d' ' -f1)" >>"$tmp/stripped"
  done <"$tmp/stripped-json"
  sort -u "$tmp/stripped" >"$out/drv-stripped.tsv"

  # (f) option snapshot
  local expr
  expr='let
    f = builtins.getFlake "'"$ref"'";
    cfg = f.nixosConfigurations.nixos.config;
    hm = cfg.home-manager.users.shmul95;
    names = l: builtins.sort builtins.lessThan (map (p: p.name or (p.pname or "unnamed")) l);
    keys = a: builtins.sort builtins.lessThan (builtins.attrNames a);
  in {
    "systemd.services" = keys cfg.systemd.services;
    "hm.systemd.user.services" = keys (hm.systemd.user.services or {});
    "environment.systemPackages" = names cfg.environment.systemPackages;
    "hm.home.packages" = names hm.home.packages;
    "hm.home.file" = keys hm.home.file;
    "services.hermes-agent.enable" = cfg.services.hermes-agent.enable or null;
    "hm.programs.tshmux.enable" = hm.programs.tshmux.enable or null;
    "hm.programs.zshmul.enable" = hm.programs.zshmul.enable or null;
    "hm.programs.shmulvim.enable" = hm.programs.shmulvim.enable or null;
    "hm.programs.djinn.enable" = hm.programs.djinn.enable or null;
    "hm.programs.shmulcode.enable" = hm.programs.shmulcode.enable or null;
    "hm.programs.shmulsidian.enable" = hm.programs.shmulsidian.enable or null;
    "hm.programs.vigil-tmux.enable" = hm.programs."vigil-tmux".enable or null;
  }'
  nix eval "${nixopts[@]}" "${ov[@]}" --impure --json --expr "$expr" >"$tmp/options.raw"
  [ -s "$tmp/options.raw" ] || die "empty options"
  jq -S . "$tmp/options.raw" >"$out/options.json"

  # (g) manifest
  wc -l <"$out/drv-map.tsv" | tr -d ' ' >"$out/drv-count"
  ( cd "$out" && sha256sum drvpath drv-map.tsv drv-edges.tsv drv-stripped.tsv options.json drv-count >MANIFEST )
  cat "$out/MANIFEST"
  echo "drvPath $(cat "$out/drvpath")"
  echo "drv-count $(cat "$out/drv-count")"
}

# ---------------------------------------------------------------- allow file
# lint_allow FILE ; prints errors to stderr, returns 2 on failure
lint_allow() {
  local f=$1 n=0 bad=0 line re reason probe
  [ -f "$f" ] || { echo "allow file missing: $f" >&2; return 2; }
  local probes=(stdenv-linux bash-5.2 glibc-2.40 nixos-system-x home-manager-generation source)
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in *$'\t'*) ;; *) echo "allow:$n: missing TAB-separated reason" >&2; bad=1; continue ;; esac
    re=${line%%$'\t'*}
    reason=${line#*$'\t'}
    [ -n "$re" ] && [ -n "${reason//[[:space:]]/}" ] || { echo "allow:$n: empty regex or reason" >&2; bad=1; continue; }
    case "$re" in '^'*'$') ;; *) echo "allow:$n: regex must be anchored ^...\$: $re" >&2; bad=1; continue ;; esac
    for probe in "${probes[@]}"; do
      if printf '%s\n' "$probe" | grep -Eq -- "$re"; then
        echo "allow:$n: regex matches generic probe name '$probe': $re" >&2; bad=1
      fi
    done
  done <"$f"
  [ "$bad" -eq 0 ] || return 2
}

# ---------------------------------------------------------------- compare
# name -> sorted comma-joined path set
name_map() {
  sort -u "$1" | awk -F'\t' '{a[$1] = (($1 in a) ? a[$1] "," : "") $2} END {for (k in a) print k "\t" a[k]}' | sort
}

cmd_compare() {
  [ $# -eq 2 ] || usage
  local A=$1 B=$2
  local d
  for d in "$A" "$B"; do
    [ -d "$d" ] || { echo "not a directory: $d" >&2; exit 2; }
    for f in drvpath drv-map.tsv drv-edges.tsv drv-stripped.tsv options.json; do
      [ -f "$d/$f" ] || { echo "missing $d/$f" >&2; exit 2; }
    done
  done
  lint_allow "$ALLOW_FILE" || exit 2
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' RETURN
  local rc=0

  local allow_sha; allow_sha=$(sha256sum "$ALLOW_FILE" | cut -d' ' -f1)
  grep -v -e '^#' -e '^$' "$ALLOW_FILE" >"$tmp/allow" || true

  local opt_diff=""
  if ! opt_diff=$(diff "$A/options.json" "$B/options.json"); then rc=1; fi

  if [ "$(cat "$A/drvpath")" = "$(cat "$B/drvpath")" ]; then
    echo "IDENTICAL drvPath"
    echo "OPTIONS"; [ -n "$opt_diff" ] && printf '%s\n' "$opt_diff"
    echo "ALLOWLIST sha256=$allow_sha"
    return "$rc"
  fi

  name_map "$A/drv-map.tsv" >"$tmp/mapA"
  name_map "$B/drv-map.tsv" >"$tmp/mapB"
  # D: status name pathsA pathsB
  awk -F'\t' -v OFS='\t' '
    FNR == NR { a[$1] = $2; next }
    { b[$1] = $2 }
    END {
      for (k in a) if (!(k in b)) print "REMOVED", k, a[k], ""
      for (k in b) if (!(k in a)) print "ADDED", k, "", b[k]
      for (k in a) if ((k in b) && a[k] != b[k]) print "CHANGED", k, a[k], b[k]
    }' "$tmp/mapA" "$tmp/mapB" | sort -t$'\t' -k2,2 >"$tmp/D"

  # DIRECT
  : >"$tmp/direct"; : >"$tmp/rest"
  local st name pa pb re reason hit
  while IFS=$'\t' read -r st name pa pb; do
    hit=""
    while IFS=$'\t' read -r re reason; do
      if printf '%s\n' "$name" | grep -Eq -- "$re"; then hit=$reason; break; fi
    done <"$tmp/allow"
    if [ -n "$hit" ]; then
      printf '%s\t%s\t%s\n' "$st" "$name" "$hit" >>"$tmp/direct"
    else
      printf '%s\t%s\t%s\t%s\n' "$st" "$name" "$pa" "$pb" >>"$tmp/rest"
    fi
  done <"$tmp/D"
  cut -f2 "$tmp/direct" >"$tmp/direct-names"

  # candidates for the referrer rule: CHANGED, one path per side
  awk -F'\t' -v OFS='\t' '$1 == "CHANGED" && $3 !~ /,/ && $4 !~ /,/ {print $2, $3, $4}' "$tmp/rest" >"$tmp/cand"
  # tagged stream for awk
  {
    sed 's/^/OK\t/' "$tmp/direct-names"
    sed 's/^/CAND\t/' "$tmp/cand"
    sed 's/^/EA\t/' "$A/drv-edges.tsv"
    sed 's/^/EB\t/' "$B/drv-edges.tsv"
    sed 's/^/SA\t/' "$A/drv-stripped.tsv"
    sed 's/^/SB\t/' "$B/drv-stripped.tsv"
  } | awk -F'\t' -v OFS='\t' '
    function nm(p,   n) { n = p; sub(/^\/nix\/store\/[^-]*-/, "", n); return n }
    $1 == "OK" { ok[$2] = 1; next }
    $1 == "CAND" { cand[$2] = 1; ca[$2] = $3; cb[$2] = $4; order[++nc] = $2; next }
    $1 == "EA" { n = nm($3); k = $2 SUBSEP n; ea[k] = (k in ea) ? ea[k] "," $3 : $3; if (!(($2 SUBSEP n) in seenA)) { seenA[$2 SUBSEP n] = 1; la[$2] = la[$2] " " n }; next }
    $1 == "EB" { n = nm($3); k = $2 SUBSEP n; eb[k] = (k in eb) ? eb[k] "," $3 : $3; if (!(($2 SUBSEP n) in seenB)) { seenB[$2 SUBSEP n] = 1; lb[$2] = lb[$2] " " n }; next }
    $1 == "SA" { sa[$2] = $3; next }
    $1 == "SB" { sb[$2] = $3; next }
    END {
      do {
        changed = 0
        for (i = 1; i <= nc; i++) {
          r = order[i]
          if (r in acc) continue
          if (sa[ca[r]] == "" || sa[ca[r]] != sb[cb[r]]) continue
          pA = ca[r]; pB = cb[r]
          nd = split(la[pA] " " lb[pB], names, " ")
          good = 1; any = 0
          delete seen
          for (j = 1; j <= nd; j++) {
            c = names[j]
            if (c == "" || (c in seen)) continue
            seen[c] = 1
            xa = ((pA SUBSEP c) in ea) ? ea[pA SUBSEP c] : ""
            xb = ((pB SUBSEP c) in eb) ? eb[pB SUBSEP c] : ""
            if (xa == xb) continue
            if ((c in ok) || (c in acc)) { any = 1 } else { good = 0; break }
          }
          if (good && any) { acc[r] = 1; changed = 1 }
        }
      } while (changed)
      for (i = 1; i <= nc; i++) {
        r = order[i]
        if (r in acc) { print "ACC", r; continue }
        pA = ca[r]; pB = cb[r]
        if (sa[pA] == "" || sa[pA] != sb[pB]) { print "UNX", r, "own text differs beyond store hashes"; continue }
        nd = split(la[pA] " " lb[pB], names, " ")
        why = "no changed child is an allowed leaf or accepted referrer"
        delete seen
        for (j = 1; j <= nd; j++) {
          c = names[j]
          if (c == "" || (c in seen)) continue
          seen[c] = 1
          xa = ((pA SUBSEP c) in ea) ? ea[pA SUBSEP c] : ""
          xb = ((pB SUBSEP c) in eb) ? eb[pB SUBSEP c] : ""
          if (xa == xb) continue
          if (!((c in ok) || (c in acc))) { why = "child " c " changed, added or removed outside allowed leaves and referrers"; break }
        }
        print "UNX", r, why
      }
    }' >"$tmp/verdict"

  grep '^ACC' "$tmp/verdict" | cut -f2 | sort >"$tmp/accepted" || true
  : >"$tmp/unexplained"
  grep '^UNX' "$tmp/verdict" | cut -f2,3 >>"$tmp/unexplained" || true
  # everything in rest that is not a candidate: unexplained with a reason
  awk -F'\t' -v OFS='\t' '
    FILENAME == ARGV[1] { c[$1] = 1; next }
    !($2 in c) {
      if ($1 == "ADDED") print $2, "ADDED, not on the allow-list"
      else if ($1 == "REMOVED") print $2, "REMOVED, not on the allow-list"
      else print $2, "CHANGED with several derivations sharing the name (conservative), not on the allow-list"
    }' "$tmp/cand" "$tmp/rest" >>"$tmp/unexplained"
  sort -u "$tmp/unexplained" -o "$tmp/unexplained"

  echo "DIRECT (allow-listed names, from tree-parity.allow)"
  [ -s "$tmp/direct" ] && awk -F'\t' '{print "  " $1 " " $2 "  [" $3 "]"}' "$tmp/direct"
  echo "REFERRERS (explained by DIRECT only)"
  [ -s "$tmp/accepted" ] && sed 's/^/  REFERRER /' "$tmp/accepted"
  echo "UNEXPLAINED"
  if [ -s "$tmp/unexplained" ]; then
    awk -F'\t' '{print "  CHANGED " $1 "  (" $2 ")"}' "$tmp/unexplained"
    rc=1
  fi
  echo "OPTIONS"
  [ -n "$opt_diff" ] && printf '%s\n' "$opt_diff"
  echo "COUNTS direct=$(wc -l <"$tmp/direct" | tr -d ' ') referrers=$(wc -l <"$tmp/accepted" | tr -d ' ') unexplained=$(wc -l <"$tmp/unexplained" | tr -d ' ')"
  echo "ALLOWLIST sha256=$allow_sha"
  if [ "$rc" -eq 0 ]; then echo "PARITY OK"; else echo "PARITY FAILED"; fi
  return "$rc"
}

# ---------------------------------------------------------------- selftest
H() { printf '/nix/store/%032d-%s' "$1" "$2"; }   # fake store path: H <n> <name>

# mkfix DIR : a baseline fixture. names: leaf (allowed), ref (referrer of leaf), top (toplevel), other
mkfix() {
  local d=$1 leafn=${2:-1} reftext=${3:-same}
  mkdir -p "$d"
  H 9 nixos-system-x.drv >"$d/drvpath"; : >"$d/drv-map.tsv"
  {
    printf 'leaf.drv\t%s\n' "$(H "$leafn" leaf.drv)"
    printf 'ref.drv\t%s\n' "$(H $((leafn + 10)) ref.drv)"
    printf 'nixos-system-x.drv\t%s\n' "$(H 9 nixos-system-x.drv)"
    printf 'other.drv\t%s\n' "$(H 5 other.drv)"
  } >"$d/drv-map.tsv"
  {
    printf '%s\t%s\n' "$(H $((leafn + 10)) ref.drv)" "$(H "$leafn" leaf.drv)"
    printf '%s\t%s\n' "$(H 9 nixos-system-x.drv)" "$(H $((leafn + 10)) ref.drv)"
    printf '%s\t%s\n' "$(H 9 nixos-system-x.drv)" "$(H 5 other.drv)"
  } >"$d/drv-edges.tsv"
  {
    printf '%s\t%s\n' "$(H "$leafn" leaf.drv)" "d-leaf-$leafn"
    printf '%s\t%s\n' "$(H $((leafn + 10)) ref.drv)" "d-ref-$reftext"
    printf '%s\t%s\n' "$(H 9 nixos-system-x.drv)" "d-top-same"
    printf '%s\t%s\n' "$(H 5 other.drv)" "d-other"
  } >"$d/drv-stripped.tsv"
  echo '{"hm.programs.tshmux.enable":true}' >"$d/options.json"
}

selftest() {
  local T; T=$(mktemp -d); trap 'rm -rf "$T"' RETURN
  local fails=0
  ok() { echo "ok   $*"; }
  ko() { echo "FAIL $*"; fails=$((fails + 1)); }
  # expect NAME EXPECTED_RC CMD... ; output kept in $T/out
  expect() {
    local label=$1 want=$2; shift 2
    local rc=0
    "$@" >"$T/out" 2>&1 || rc=$?
    if [ "$rc" -eq "$want" ]; then ok "$label (rc=$rc)"; else ko "$label (rc=$rc, wanted $want)"; sed 's/^/     | /' "$T/out"; fi
  }
  has() { if grep -Fq -- "$2" "$T/out"; then ok "$1: output has '$2'"; else ko "$1: output lacks '$2'"; sed 's/^/     | /' "$T/out"; fi; }
  hasnt() { if grep -Fq -- "$2" "$T/out"; then ko "$1: output has '$2'"; else ok "$1: output lacks '$2'"; fi; }

  local FX=$T/fx; mkdir -p "$FX"
  cp "$SELF_DIR/tree-parity.sh" "$FX/tree-parity.sh"
  local FS="$FX/tree-parity.sh"
  printf '# fixture\n^leaf\\.drv$\tfixture leaf\n' >"$FX/tree-parity.allow"
  cmp_() { bash "$FS" compare "$@"; }

  # real allow-list lint
  expect "lint of the committed tree-parity.allow" 0 lint_allow "$ALLOW_FILE"

  # Case 1: identical
  mkfix "$T/a1"; mkfix "$T/b1"
  expect "case 1 identical" 0 cmp_ "$T/a1" "$T/b1"; has "case 1" "IDENTICAL drvPath"

  # Case 2: hash-only change, name not allowed (other.drv gets a new hash, same name)
  mkfix "$T/a2"; mkfix "$T/b2"
  H 99 nixos-system-x.drv >"$T/b2/drvpath"
  sed -i "s|$(H 5 other.drv)|$(H 6 other.drv)|" "$T/b2/drv-map.tsv" "$T/b2/drv-edges.tsv" "$T/b2/drv-stripped.tsv"
  expect "case 2 hash-only change (hash-only change, name not allowed)" 1 cmp_ "$T/a2" "$T/b2"; has "case 2" "CHANGED other.drv"
  TREE_PARITY_ALLOW='.*' expect "case 2 with TREE_PARITY_ALLOW set is unaffected" 1 cmp_ "$T/a2" "$T/b2"

  # Case 3: allowed leaf changed, referrer edge + equal digest, toplevel also referrer
  mkfix "$T/a3" 1 same; mkfix "$T/b3" 2 same
  H 99 nixos-system-x.drv >"$T/b3/drvpath"
  # toplevel path stays (name map must show a change): give toplevel a new path in B
  sed -i "s|$(H 9 nixos-system-x.drv)|$(H 98 nixos-system-x.drv)|g" "$T/b3/drv-map.tsv" "$T/b3/drv-edges.tsv" "$T/b3/drv-stripped.tsv"
  expect "case 3 allowed leaf + referrers" 0 cmp_ "$T/a3" "$T/b3"
  has "case 3" "DIRECT"; has "case 3" "REFERRERS (explained by DIRECT only)"; has "case 3" "leaf.drv"; has "case 3" "REFERRER ref.drv"; has "case 3" "REFERRER nixos-system-x.drv"

  # Case 4: referrer digest differs
  cp -r "$T/b3" "$T/b4"
  sed -i "s|d-ref-same|d-ref-changed|" "$T/b4/drv-stripped.tsv"
  expect "case 4 referrer own text differs" 1 cmp_ "$T/a3" "$T/b4"; has "case 4" "own text differs beyond store hashes"

  # Case 5: referrer gained an unrelated child
  cp -r "$T/b3" "$T/b5"
  printf 'newchild.drv\t%s\n' "$(H 70 newchild.drv)" >>"$T/b5/drv-map.tsv"
  printf '%s\t%s\n' "$(H 12 ref.drv)" "$(H 70 newchild.drv)" >>"$T/b5/drv-edges.tsv"
  expect "case 5 referrer gained a non-allowed child" 1 cmp_ "$T/a3" "$T/b5"; has "case 5" "newchild.drv"

  # Case 6: edge referrer -> leaf missing on both sides
  cp -r "$T/b3" "$T/b6"; cp -r "$T/a3" "$T/a6"
  grep -vF "$(H 1 leaf.drv)" "$T/a6/drv-edges.tsv" >"$T/a6/e" && mv "$T/a6/e" "$T/a6/drv-edges.tsv"
  grep -vF "$(H 2 leaf.drv)" "$T/b6/drv-edges.tsv" >"$T/b6/e" && mv "$T/b6/e" "$T/b6/drv-edges.tsv"
  expect "case 6 missing edge to the allowed leaf" 1 cmp_ "$T/a6" "$T/b6"; has "case 6" "ref.drv"

  # Case 7: ADDED not allowed / ADDED allowed
  mkfix "$T/a7"; mkfix "$T/b7"
  H 99 nixos-system-x.drv >"$T/b7/drvpath"
  printf 'extra.drv\t%s\n' "$(H 71 extra.drv)" >>"$T/b7/drv-map.tsv"
  expect "case 7 ADDED not on allow-list" 1 cmp_ "$T/a7" "$T/b7"; has "case 7" "extra.drv"
  mkfix "$T/a7b"; mkfix "$T/b7b"
  H 99 nixos-system-x.drv >"$T/b7b/drvpath"
  printf 'leaf2.drv\t%s\n' "$(H 72 leaf2.drv)" >>"$T/b7b/drv-map.tsv"
  cp "$FX/tree-parity.allow" "$FX/allow.save"
  printf '^leaf2\\.drv$\tfixture added leaf\n' >>"$FX/tree-parity.allow"
  expect "case 7 ADDED on allow-list" 0 cmp_ "$T/a7b" "$T/b7b"
  cp "$FX/allow.save" "$FX/tree-parity.allow"

  # Case 8: options differ
  mkfix "$T/a8"; mkfix "$T/b8"
  echo '{"hm.programs.tshmux.enable":false}' >"$T/b8/options.json"
  expect "case 8 options boolean differs" 1 cmp_ "$T/a8" "$T/b8"; has "case 8" "OPTIONS"
  cp -r "$T/b3" "$T/b8b"; echo '{"hm.programs.tshmux.enable":false}' >"$T/b8b/options.json"
  expect "case 8 options differ even with allowed deltas" 1 cmp_ "$T/a3" "$T/b8b"

  # Case 9: CLI overrides rejected
  expect "case 9 --allow rejected" 2 cmp_ "$T/a2" "$T/b2" --allow 'x'; has "case 9" "usage"
  expect "case 9 --explained-by rejected" 2 cmp_ "$T/a2" "$T/b2" --explained-by 'x'
  expect "case 9 unknown flag rejected" 2 cmp_ "$T/a2" "$T/b2" --nope
  expect "case 9 missing dir rejected" 2 cmp_ "$T/a2"
  echo "CLI override rejected"

  # Case 10: lint
  local L="$T/lint"
  printf '^leaf\\.drv\treason\n' >"$L"; expect "case 10 unanchored (no \$)" 2 lint_allow "$L"
  printf 'leaf\\.drv$\treason\n' >"$L"; expect "case 10 unanchored (no ^)" 2 lint_allow "$L"
  printf '^.*$\treason\n' >"$L"; expect "case 10 matches generic probes" 2 lint_allow "$L"
  printf '^.*source.*$\treason\n' >"$L"; expect "case 10 matches probe 'source'" 2 lint_allow "$L"
  printf '^leaf\\.drv$\n' >"$L"; expect "case 10 missing reason" 2 lint_allow "$L"
  printf '^leaf\\.drv$\t\n' >"$L"; expect "case 10 empty reason" 2 lint_allow "$L"
  printf '# c\n^leaf\\.drv$\twhy\n' >"$L"; expect "case 10 valid file" 0 lint_allow "$L"
  cp "$FX/tree-parity.allow" "$FX/allow.save"
  printf '^.*$\tbroad\n' >"$FX/tree-parity.allow"
  expect "case 10 compare refuses a bad allow file" 2 cmp_ "$T/a2" "$T/b2"
  cp "$FX/allow.save" "$FX/tree-parity.allow"

  # Case 11: multi-path name that differs
  mkfix "$T/a11"; mkfix "$T/b11"
  H 99 nixos-system-x.drv >"$T/b11/drvpath"
  printf 'dup.drv\t%s\ndup.drv\t%s\n' "$(H 80 dup.drv)" "$(H 81 dup.drv)" >>"$T/a11/drv-map.tsv"
  printf 'dup.drv\t%s\ndup.drv\t%s\n' "$(H 80 dup.drv)" "$(H 82 dup.drv)" >>"$T/b11/drv-map.tsv"
  expect "case 11 multi-path name differs" 1 cmp_ "$T/a11" "$T/b11"; has "case 11" "several derivations sharing the name"

  hasnt "sanity" "this string is never printed"
  if [ "$fails" -eq 0 ]; then echo "selftest PASSED"; else echo "selftest FAILED ($fails)"; return 1; fi
}

case "${1:-}" in
  capture) shift; cmd_capture "$@" ;;
  compare) shift; cmd_compare "$@" ;;
  selftest) [ $# -eq 1 ] || usage; selftest ;;
  *) usage ;;
esac
