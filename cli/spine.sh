# spine: local workflow CLI (dev, gc, test).
# No shebang: writeShellApplication adds it plus `set -euo pipefail`.
# Tests run this file as `bash cli/spine.sh`.

DRY_RUN=${SPINE_DRY_RUN:-0}
SPINE_REPO=${SPINE_REPO:-shmul95/hosts}
HOST_OPT=""
FLAKE_OPT=""
NO_PUSH=0

usage() {
  cat <<'EOF'
Usage: spine [global flags] <command> [args]

Commands:
  dev <name>   Clone input <name> into ~/.spine/<name> and build the host with it overridden
  gc           Remove clean, fully pushed clones under ~/.spine
  test         Build and activate the host without touching the boot entry
  status       Show locked pack revisions vs the latest upstream (all-or-nothing updates);
               `status --tree` prints the lock graph as a tree
  switch       Build and activate from the pushed GitHub remote
  update       nix flake update [INPUT...] on the host clone; commit+push flake.lock; --all for every repo

Global flags:
  --host NAME    Host to build (default: hostname)
  --flake DIR    Host flake directory (default: $SPINE_FLAKE, else ~/Repositories/hosts; never the current directory)
  --dry-run      Print each command instead of running it
  -h, --help     Show help (also: spine <command> --help)

Environment:
  SPINE_PLATFORM   nixos | darwin | home-manager (default: detected)
  SPINE_FLAKE      default host flake directory
  SPINE_HOME       clone directory (default: ~/.spine)
  SPINE_DRY_RUN    1 = same as --dry-run
EOF
}

usage_dev() {
  cat <<'EOF'
Usage: spine [--host NAME] [--flake DIR] dev [--activate] [--dry-run] <name>

Resolve <name> from the host flake lock, clone it over ssh into
$SPINE_HOME/<name> (reused if present, never pulled), then build the host with
--override-input <name> path:<clone>. --activate turns the build into a test.
<name> may be "hosts": the clone is then the flake to build, no override.
EOF
}

usage_gc() {
  cat <<'EOF'
Usage: spine gc [--dry-run]

Remove clones under $SPINE_HOME (default ~/.spine) that are clean and fully
pushed. Dirty, unpushed or non-git directories are kept and listed with the
reason. Exit 1 if anything was kept, else 0.
EOF
}

usage_test() {
  cat <<'EOF'
Usage: spine [--host NAME] [--flake DIR] test [--dry-run] [--override-input NAME DIR]...

  nixos         nixos-rebuild test --flake path:DIR#HOST --sudo (boot entry unchanged)
  home-manager  home-manager build, then run <result>/activate
  darwin        no test mode: use 'spine dev' to build only
EOF
}

die() {
  echo "spine: $*" >&2
  exit 1
}

run() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '+ '
    printf '%q ' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

platform() {
  if [ -n "${SPINE_PLATFORM:-}" ]; then
    case "$SPINE_PLATFORM" in
      nixos | darwin | home-manager) echo "$SPINE_PLATFORM" ;;
      *) die "invalid SPINE_PLATFORM '$SPINE_PLATFORM' (allowed: nixos, darwin, home-manager)" ;;
    esac
    return 0
  fi
  if [ "$(uname -s)" = Darwin ]; then
    echo darwin
  elif [ -e /etc/NIXOS ]; then
    echo nixos
  else
    echo home-manager
  fi
}

platform_cmd() {
  local p
  p=$(platform)
  case "$p" in
    nixos) echo nixos-rebuild ;;
    darwin) echo darwin-rebuild ;;
    home-manager) echo home-manager ;;
  esac
}

host_name() {
  if [ -n "$HOST_OPT" ]; then
    echo "$HOST_OPT"
  elif [ -n "${SPINE_HOST:-}" ]; then
    echo "$SPINE_HOST"
  else
    hostname
  fi
}

flake_dir() {
  local d
  if [ -n "$FLAKE_OPT" ]; then
    d=$FLAKE_OPT
  elif [ -n "${SPINE_FLAKE:-}" ]; then
    d=$SPINE_FLAKE
  else
    d=$(spine_home)/$(basename "$SPINE_REPO")
    ensure_clone "$SPINE_REPO" "$d"
  fi
  d=$(realpath -m -- "$d")
  [ "$DRY_RUN" = 1 ] || [ -f "$d/flake.nix" ] || die "no flake.nix in '$d' (pass --flake DIR or set SPINE_FLAKE)"
  echo "$d"
}

# ensure_clone OWNER/REPO DIR: clone over ssh when missing, else fast-forward.
ensure_clone() {
  local repo=$1 dir=$2
  if [ -d "$dir/.git" ]; then
    [ "$DRY_RUN" = 1 ] || git -C "$dir" pull -q --ff-only || die "cannot fast-forward $dir (resolve it by hand)"
  else
    run mkdir -p "$(dirname "$dir")" >&2
    run git clone -q -- "git@github.com:$repo.git" "$dir" >&2 || die "cannot clone $repo"
  fi
}

flake_ref() {
  echo "path:$(flake_dir)"
}

spine_home() {
  local h r hr
  h=${SPINE_HOME-$HOME/.spine}
  [ -n "$h" ] || die "SPINE_HOME is empty; refusing (unset it or point it to a dedicated directory)"
  r=$(realpath -m -- "$h")
  hr=$(realpath -m -- "$HOME")
  if [ "$r" = / ] || [ "$r" = "$hr" ]; then
    die "SPINE_HOME resolves to '$r'; refusing (point it to a dedicated directory)"
  fi
  echo "$r"
}

# rebuild MODE DIR HOST ARGS...: run the platform command against path:DIR#HOST.
rebuild() {
  local mode=$1 dir=$2 host=$3
  shift 3
  local -a extra=()
  if [ "$mode" = test ] && [ "$(platform)" = nixos ]; then
    extra+=(--sudo)
  fi
  run "$(platform_cmd)" "$mode" --flake "path:$dir#$host" "${extra[@]}" "$@" --no-write-lock-file
}

# test_flow DIR HOST [--override-input NAME path:DIR]...: build and activate
# without touching the boot entry. Shared by `spine test` and `dev --activate`.
test_flow() {
  local dir=$1 host=$2
  shift 2
  case "$(platform)" in
    nixos) rebuild test "$dir" "$host" "$@" ;;
    home-manager)
      local out
      out=$(mktemp -d)
      run home-manager build --flake "path:$dir#$host" "$@" --no-write-lock-file -o "$out/result"
      run "$out/result/activate"
      rm -rf -- "$out"
      ;;
    darwin) die "darwin-rebuild has no test mode; use 'spine dev' (without --activate) to build only" ;;
  esac
}

cmd_dev() {
  local activate=0 name=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --activate) activate=1 ;;
      --dry-run) DRY_RUN=1 ;;
      --host)
        [ $# -ge 2 ] || die "--host needs a NAME"
        HOST_OPT=$2
        shift
        ;;
      --flake)
        [ $# -ge 2 ] || die "--flake needs a DIR"
        FLAKE_OPT=$2
        shift
        ;;
      --)
        shift
        break
        ;;
      -*) die "dev: unknown option '$1' (see: spine dev --help)" ;;
      *)
        [ -z "$name" ] || die "dev: only one <name> allowed (got '$name' and '$1')"
        name=$1
        ;;
    esac
    shift
  done
  if [ -z "$name" ] && [ $# -gt 0 ]; then
    name=$1
    shift
  fi
  if [ -z "$name" ]; then
    usage_dev >&2
    exit 2
  fi
  [ $# -eq 0 ] || die "dev: unexpected argument '$1'"
  if ! [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || [[ $name == *..* ]]; then
    die "dev: invalid name '$name' (letters, digits, '.', '_', '-'; no '/', no '..', no leading '-')"
  fi

  local fdir host url home dest mode=build
  fdir=$(flake_dir)
  host=$(host_name)
  home=$(spine_home)
  dest=$home/$name

  if [ "$name" = hosts ]; then
    url=$(git -C "$fdir" remote get-url origin 2>/dev/null || true)
    [ -n "$url" ] || url=git@github.com:shmul95/hosts.git
  else
    local meta node orig type
    meta=$(nix flake metadata --json "path:$fdir")
    node=$(jq -r --arg n "$name" '.locks.nodes.root.inputs[$n] | if type == "string" then . else empty end' <<<"$meta")
    if [ -z "$node" ]; then
      {
        echo "spine: unknown input '$name'. Known inputs:"
        { jq -r '.locks.nodes.root.inputs | keys[]' <<<"$meta"; echo hosts; } | sort -u | jq -R '"  " + .' -r
      } >&2
      exit 1
    fi
    orig=$(jq -c --arg n "$node" '.locks.nodes[$n].original // empty' <<<"$meta")
    [ -n "$orig" ] || die "dev: input '$name' has no original source in the lock"
    type=$(jq -r '.type' <<<"$orig")
    case "$type" in
      github) url="git@github.com:$(jq -r '.owner' <<<"$orig")/$(jq -r '.repo' <<<"$orig").git" ;;
      git) url=$(jq -r '.url' <<<"$orig") ;;
      *) die "dev: input '$name' has unsupported source type '$type' (only github and git)" ;;
    esac
  fi

  if [ ! -e "$dest" ]; then
    run mkdir -p -- "$home"
    run git clone -- "$url" "$dest"
  else
    echo "reusing existing clone: $dest"
  fi

  if [ "$name" = hosts ]; then
    fdir=$dest
    if [ "$activate" = 1 ]; then
      test_flow "$fdir" "$host"
    else
      rebuild "$mode" "$fdir" "$host"
    fi
  elif [ "$activate" = 1 ]; then
    test_flow "$fdir" "$host" --override-input "$name" "path:$dest"
  else
    rebuild "$mode" "$fdir" "$host" --override-input "$name" "path:$dest"
  fi
}
cmd_gc() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      *) die "gc: unknown argument '$1' (see: spine gc --help)" ;;
    esac
    shift
  done

  local home d name real kept=0 reason top n
  home=$(spine_home)
  if [ ! -d "$home" ]; then
    echo "nothing to clean ($home does not exist)"
    return 0
  fi

  shopt -s nullglob dotglob
  for d in "$home"/*; do
    name=$(basename "$d")
    reason=""
    if [ -L "$d" ]; then
      reason="symlink (not removed)"
    elif [ ! -d "$d" ]; then
      reason="not a directory"
    else
      real=$(realpath -- "$d")
      top=$(git -C "$d" rev-parse --show-toplevel 2>/dev/null || true)
      if [ -z "$top" ] || [ "$(realpath -- "$top")" != "$real" ]; then
        reason="not a git repository"
      elif [ -n "$(git -C "$d" status --porcelain 2>/dev/null)" ]; then
        reason="uncommitted changes"
      elif ! n=$(git -C "$d" rev-list --count HEAD --not --remotes 2>/dev/null); then
        reason="cannot determine push state"
      elif [ "$n" -gt 0 ]; then
        reason="unpushed commits"
      else
        case "$real" in
          "$home"/*) ;;
          *) reason="outside $home (not removed)" ;;
        esac
      fi
    fi
    if [ -n "$reason" ]; then
      echo "kept: $name ($reason)"
      kept=$((kept + 1))
    else
      run rm -rf -- "$d"
      if [ "$DRY_RUN" = 1 ]; then echo "would remove: $name"; else echo "removed: $name"; fi
    fi
  done
  shopt -u nullglob dotglob

  if [ "$kept" -gt 0 ]; then
    echo "$kept kept"
    return 1
  fi
  return 0
}
cmd_test() {
  local name dir
  local -a ov=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      --host)
        [ $# -ge 2 ] || die "--host needs a NAME"
        HOST_OPT=$2
        shift
        ;;
      --flake)
        [ $# -ge 2 ] || die "--flake needs a DIR"
        FLAKE_OPT=$2
        shift
        ;;
      --override-input)
        if [ $# -lt 3 ]; then
          echo "spine: test: --override-input needs NAME and DIR" >&2
          usage_test >&2
          exit 2
        fi
        name=$2
        [ -d "$3" ] || die "test: override directory '$3' does not exist"
        dir=$(realpath -- "$3")
        ov+=(--override-input "$name" "path:$dir")
        shift 2
        ;;
      *) die "test: unknown argument '$1' (see: spine test --help)" ;;
    esac
    shift
  done

  local fdir host
  fdir=$(flake_dir)
  host=$(host_name)
  test_flow "$fdir" "$host" "${ov[@]}"
}

usage_switch() {
  cat <<'USAGE'
Usage: spine [--host NAME] switch [--dry-run]

Switch the host from the pushed remote, wherever you run it from:
  nixos         nixos-rebuild switch --flake git+ssh://git@github.com/$SPINE_REPO.git#HOST --sudo
  darwin        darwin-rebuild switch --flake <same>#HOST
  home-manager  home-manager switch --flake <same>#HOST
$SPINE_REPO defaults to shmul95/hosts. Run `spine update` first so the lock is pushed.
USAGE
}

cmd_switch() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      --host) [ $# -ge 2 ] || die "--host needs a NAME"; HOST_OPT=$2; shift ;;
      --flake) [ $# -ge 2 ] || die "--flake needs a DIR"; FLAKE_OPT=$2; shift ;;
      *) die "switch: unknown argument '$1' (see: spine switch --help)" ;;
    esac
    shift
  done
  local ref host
  ref="git+ssh://git@github.com/$SPINE_REPO.git"
  host=$(host_name)
  if [ "$(platform)" = nixos ]; then
    run "$(platform_cmd)" switch --refresh --flake "$ref#$host" --sudo
  else
    run "$(platform_cmd)" switch --refresh --flake "$ref#$host"
  fi
}

# ---- status: lock reading helpers (reused by update/switch) ----

GITHUB_BASE=${SPINE_GITHUB_BASE:-https://github.com}
LOCK_OPT=""

# Names that get a row in `status` (a display filter only: it names rows, never
# relations; the tree view and the rows come from the lock edges). Everything
# else (nixpkgs, home-manager, ...) is never a row.
PACK_INPUTS=(gsd rea shmulcode shmulvim tshmux zshmul vigil-tmux djinn hermes-shmulsidian shmulsidian-pack)

# jq: resolve a node name or a follows path (array, walked from root,
# recursively, depth guard 10) to a node name; null if it cannot be resolved.
# shellcheck disable=SC2016
JQ_RES='
def res($nodes; $t; $d):
  if $d > 10 then null
  elif ($t | type) == "string" then $t
  elif ($t | type) == "array" then
    reduce $t[] as $k ("root";
      if . == null then null
      else ($nodes[.].inputs[$k]) as $x | if $x == null then null else res($nodes; $x; $d + 1) end end)
  else null end;
'

usage_status() {
  cat <<'EOF'
Usage: spine [--flake DIR] status [--short] [--tree] [--lock FILE]

Show the locked revision of every spine pack input (gsd, rea, shmulcode, ...)
found in the host flake.lock next to the latest remote tag, and whether the
lock is behind the ref the input tracks (ok | behind | ?). Offline-tolerant:
unreachable remotes show '?' and the exit status stays 0.

  --short      one line for a statusline: 'spine: ok', 'spine: N behind' or 'spine: ?'
  --tree       print the whole lock graph under spine as an indented tree (rev and
               ok|behind|?); a follows edge prints as `name -> path`, `?` if unresolved
  --lock FILE  read FILE instead of <flake>/flake.lock

If /run/current-system/configuration-revision exists a 'system:' line is shown.
Updates are all-or-nothing: 'spine update' moves every pack input together.
To hold one back, pin that input in spine's flake.
EOF
}

lock_file() {
  local f
  if [ -n "$LOCK_OPT" ]; then
    f=$LOCK_OPT
  else
    f=$(flake_dir)/flake.lock
  fi
  [ -f "$f" ] || die "no flake.lock at '$f'"
  echo "$f"
}

# lock_spine_inputs LOCK: TSV name, owner/repo, rev, tracked ref for each pack
# input found under the spine node: a breadth-first walk over `inputs` edges
# (follows resolved, visited-node set, depth guard 10), deduped by node,
# github nodes only. Works for the old flat lock and the nested root-pack lock.
lock_spine_inputs() {
  local lock=$1 packs sp
  packs=$(jq -cn '$ARGS.positional' --args "${PACK_INPUTS[@]}")
  sp=$(jq -r "$JQ_RES"'. as $root | res($root.nodes; $root.nodes.root.inputs.spine; 0) // empty' "$lock") ||
    die "cannot read '$lock'"
  [ -n "$sp" ] || sp=root # the flake is spine itself: its own inputs are the packs
  jq -r --argjson packs "$packs" --arg sp "$sp" "$JQ_RES"'
    . as $root
    | def edges($n): ($root.nodes[$n].inputs // {}) | to_entries
        | map({name: .key, node: res($root.nodes; .value; 0)}) | map(select(.node != null));
    reduce range(0; 10) as $i ({seen: [$sp], front: [$sp], rows: []};
        (.front | map(edges(.)) | add // []) as $es
        | .rows += [ $es[] | select(.name as $k | $packs | index($k)) ]
        | (([ $es[].node ] | unique) - .seen) as $next
        | (.seen += $next) | (.front = $next))
    | .rows
    | reduce .[] as $e ([]; if any(.[]; .node == $e.node) then . else . + [$e] end)
    | .[] | . as $e | $root.nodes[$e.node] as $nd
    | select($nd.locked.type == "github" and ($nd.locked.rev // "") != "")
    | [$e.name, "\($nd.locked.owner)/\($nd.locked.repo)", $nd.locked.rev, ($nd.original.ref // "")]
    | @tsv' "$lock"
}

# BEGIN tree
# lock_tree LOCK: TSV depth, name, kind, target, owner/repo, rev, ref for every
# edge under the spine node, derived from the lock graph alone (no relations
# are known here). kind: node (descended once), ref (node already shown,
# target = its path), follow (target = path or ?), root, spine.
lock_tree() {
  local lock=$1 sp
  sp=$(jq -r "$JQ_RES"'. as $root | res($root.nodes; $root.nodes.root.inputs.spine; 0) // empty' "$lock") ||
    die "cannot read '$lock'"
  [ -n "$sp" ] || sp=root # the flake is spine itself: its own inputs are the packs
  jq -r --arg sp "$sp" "$JQ_RES"'
    . as $root
    | def info($n): $root.nodes[$n] as $nd
        | if ($nd.locked.type // "") == "github" then
            ["\($nd.locked.owner)/\($nd.locked.repo)", ($nd.locked.rev // ""), ($nd.original.ref // "")]
          else ["", "", ""] end;
      def walk($node; $path; $d; $seen0):
        reduce (($root.nodes[$node].inputs // {}) | to_entries[]) as $e ({lines: [], seen: $seen0};
          ($path + "/" + $e.key) as $p | $e.value as $v
          | if ($v | type) == "array" then
              .lines += [[$d, $e.key, "follow",
                          (if res($root.nodes; $v; 0) == null then "?" else ($v | join("/")) end), "", "", ""]]
            elif ($v | type) != "string" then .
            elif .seen[$v] != null then
              .lines += [[$d, $e.key, "ref", .seen[$v], "", "", ""]]
            elif $d >= 10 then
              .lines += [[$d, $e.key, "ref", "?", "", "", ""]]
            else
              (.seen[$v] = $p) | walk($v; $p; $d + 1; .seen) as $r
              | .lines += [[$d, $e.key, "node", $v] + info($v)] + $r.lines
              | .seen = $r.seen
            end);
      walk($sp; "spine"; 2; {($sp): "spine"}).lines as $ls
      | ([0, "root", "root", "", "", "", ""], [1, "spine", "spine", $sp] + info($sp)), $ls[]
      | @tsv' "$lock"
}

# cmd_status_tree LOCK: print the lock graph under spine, two spaces per level.
cmd_status_tree() {
  local d name kind target repo rev ref state pad head rows
  rows=$(lock_tree "$1")
  while IFS=$'\t' read -r d name kind target repo rev ref; do
    pad=$(printf '%*s' $((d * 2)) '')
    case "$kind" in
      root) echo "$name" ;;
      follow | ref) echo "$pad$name -> $target" ;;
      *)
        state=-
        if [[ $repo =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && [[ $rev =~ ^[0-9a-f]{7,64}$ ]]; then
          if head=$(remote_head "$repo" "$ref"); then
            if [ "$head" = "$rev" ]; then state=ok; else state=behind; fi
          else
            state='?'
          fi
        fi
        rev=${rev:0:7}
        echo "$pad$name  ${rev:--}  $state"
        ;;
    esac
  done <<<"$rows"
}
# END tree

# remote_head OWNER/REPO REF: rev of REF (HEAD if empty) on the remote, rc 1 if unreachable.
remote_head() {
  local out line
  local -a pats
  if [ -z "$2" ]; then
    pats=(HEAD)
  elif [[ $2 =~ ^[A-Za-z0-9._/-]+$ ]]; then
    case "$2" in
      refs/*) pats=("$2") ;;
      *) pats=("refs/heads/$2" "refs/tags/$2" "refs/tags/$2^{}") ;;
    esac
  else
    return 1
  fi
  out=$(timeout 20 git ls-remote "$GITHUB_BASE/$1" "${pats[@]}" 2>/dev/null) || return 1
  line=$(grep -F '^{}' <<<"$out" | head -n 1 || true)
  [ -n "$line" ] || line=$(head -n 1 <<<"$out")
  [ -n "$line" ] || return 1
  echo "${line%%[[:space:]]*}"
}

# remote_tag OWNER/REPO: highest version-sorted tag, '-' if none, '?' if unreachable.
remote_tag() {
  local out t
  if out=$(timeout 20 git ls-remote --tags "$GITHUB_BASE/$1" 2>/dev/null); then
    t=$(grep -v '\^{}$' <<<"$out" | grep -o 'refs/tags/.*' | sort -V | tail -n 1 || true)
    if [ -n "$t" ]; then
      echo "${t#refs/tags/}"
    else
      echo -
    fi
    return 0
  fi
  echo '?'
}

cmd_status() {
  local short=0 tree=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --short) short=1 ;;
      --tree) tree=1 ;;
      --lock)
        [ $# -ge 2 ] || die "--lock needs a FILE"
        LOCK_OPT=$2
        shift
        ;;
      *) die "status: unknown argument '$1' (see: spine status --help)" ;;
    esac
    shift
  done

  local lock rows name repo rev ref head tag state behind=0 unknown=0 sysfile
  lock=$(lock_file)
  if [ "$tree" = 1 ]; then
    cmd_status_tree "$lock"
    return 0
  fi
  rows=$(lock_spine_inputs "$lock")

  if [ "$short" = 0 ]; then
    sysfile=${SPINE_CURRENT_SYSTEM:-/run/current-system}/configuration-revision
    if [ -r "$sysfile" ]; then
      echo "system: $(head -n 1 "$sysfile")"
    fi
    printf '%-20s %-9s %-14s %s\n' INPUT LOCKED LATEST-TAG STATE
  fi

  while IFS=$'\t' read -r name repo rev ref; do
    [ -n "$name" ] || continue
    if ! [[ $repo =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || ! [[ $rev =~ ^[0-9a-f]{7,64}$ ]]; then
      continue
    fi
    if head=$(remote_head "$repo" "$ref"); then
      if [ "$head" = "$rev" ]; then
        state=ok
      else
        state=behind
        behind=$((behind + 1))
      fi
    else
      state='?'
      unknown=$((unknown + 1))
    fi
    if [ "$short" = 0 ]; then
      tag=$(remote_tag "$repo")
      printf '%-20s %-9s %-14s %s\n' "$name" "${rev:0:8}" "$tag" "$state"
    fi
  done <<<"$rows"

  if [ "$short" = 1 ]; then
    if [ "$behind" -gt 0 ]; then
      echo "spine: $behind behind"
    elif [ "$unknown" -gt 0 ]; then
      echo "spine: ?"
    else
      echo "spine: ok"
    fi
  else
    echo
    echo "Updates are all-or-nothing; to hold one input back, pin it in spine's flake."
  fi
}

usage_update() {
  cat <<'USAGE'
Usage: spine [--host NAME] [--flake DIR] update [--all] [--no-push] [--dry-run] [INPUT...]

Run `nix flake update [INPUT...] --flake DIR` (no INPUT = every input). DIR is
--flake, $SPINE_FLAKE, else $SPINE_HOME/<repo> (default ~/.spine/hosts, cloned
from git@github.com:$SPINE_REPO on first use, default shmul95/hosts). Works from
any directory. Prints `name: OLD -> NEW` per changed pack input, then commits only
flake.lock as "chore: update flake.lock" and pushes it (--no-push: leave it).
--all updates every repo of the owner that the lock reaches, leaves first, each in
~/.spine/<name>, committing and pushing each flake.lock before the next.
USAGE
}

# lock_spine_rev LOCK: locked rev of the node the root `spine` input resolves to.
lock_spine_rev() {
  jq -r "$JQ_RES"'. as $root | res($root.nodes; $root.nodes.root.inputs.spine; 0) as $n
    | if $n == null then "" else ($root.nodes[$n].locked.rev // "") end' "$1"
}

commit_lock() {
  local dir=$1
  [ -d "$dir/.git" ] || return 0
  [ -n "$(git -C "$dir" status --porcelain -- flake.lock)" ] || return 0
  [ "$NO_PUSH" = 1 ] && { echo "$(basename "$dir"): flake.lock changed (not committed: --no-push)"; return 0; }
  git -C "$dir" add flake.lock
  git -C "$dir" commit -q -m "chore: update flake.lock" -- flake.lock
  git -C "$dir" push -q || die "push failed in $dir"
  echo "$(basename "$dir"): committed and pushed flake.lock"
}

# update_all: refresh every repo of the owner that the host lock reaches, leaves
# first (a repo is updated only after the repos it locks), commit + push each lock.
update_all() {
  local hosts home owner name rdir progress dep ready
  hosts=$(flake_dir)
  home=$(spine_home)
  owner=${SPINE_REPO%/*}
  local -a repos=() order=()
  mapfile -t repos < <({ echo "$SPINE_REPO"; jq -r --arg o "$owner" '.nodes[].locked | select(.type == "github" and .owner == $o) | "\(.owner)/\(.repo)"' "$hosts/flake.lock"; } | sort -u)
  for name in "${repos[@]}"; do
    [ "$name" = "$SPINE_REPO" ] && continue
    ensure_clone "$name" "$home/${name#*/}"
  done
  local -A deps=()
  for name in "${repos[@]}"; do
    rdir=$home/${name#*/}; [ "$name" = "$SPINE_REPO" ] && rdir=$hosts
    deps[$name]=$({ [ -f "$rdir/flake.lock" ] && jq -r --arg o "$owner" --arg s "$name" '.nodes[].locked | select(.type == "github" and .owner == $o) | "\(.owner)/\(.repo)" | select(. != $s)' "$rdir/flake.lock" | sort -u | tr '\n' ' '; } || true)
  done
  local -A done_=()
  progress=1
  while [ ${#order[@]} -lt ${#repos[@]} ] && [ "$progress" = 1 ]; do
    progress=0
    for name in "${repos[@]}"; do
      [ -n "${done_[$name]:-}" ] && continue
      ready=1
      for dep in ${deps[$name]}; do
        [ -n "${done_[$dep]:-}" ] || { printf '%s\n' "${repos[@]}" | grep -qx "$dep" && ready=0; }
      done
      if [ "$ready" = 1 ]; then order+=("$name"); done_[$name]=1; progress=1; fi
    done
  done
  for name in "${repos[@]}"; do [ -n "${done_[$name]:-}" ] || order+=("$name"); done
  for name in "${order[@]}"; do
    rdir=$home/${name#*/}; [ "$name" = "$SPINE_REPO" ] && rdir=$hosts
    echo "== $name"
    run nix flake update --flake "$rdir" || die "update: nix flake update failed in $name"
    [ "$DRY_RUN" = 1 ] || commit_lock "$rdir"
  done
}

cmd_update() {
  local -a pkgs=()
  local all=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      --no-push) NO_PUSH=1 ;;
      --dry-run) DRY_RUN=1 ;;
      --host)
        [ $# -ge 2 ] || die "--host needs a NAME"
        HOST_OPT=$2
        shift
        ;;
      --flake | --repo)
        [ $# -ge 2 ] || die "$1 needs a DIR"
        FLAKE_OPT=$2
        shift
        ;;
      -*) die "update: unknown argument '$1' (see: spine update --help)" ;;
      *) pkgs+=("$1") ;;
    esac
    shift
  done

  if [ "$all" = 1 ]; then update_all; return 0; fi

  local fdir lock
  fdir=$(flake_dir)

  if [ "$DRY_RUN" = 1 ]; then
    run nix flake update "${pkgs[@]}" --flake "$fdir"
    return 0
  fi
  lock=$(lock_file)

  local before_sp before_in after_sp after_in
  before_sp=$(lock_spine_rev "$lock")
  before_in=$(lock_spine_inputs "$lock")
  nix flake update "${pkgs[@]}" --flake "$fdir" || die "update: nix flake update failed"
  after_sp=$(lock_spine_rev "$lock")
  after_in=$(lock_spine_inputs "$lock")

  local -A old=()
  local n r changed=0 o
  while IFS=$'\t' read -r n _ r _; do
    [ -n "$n" ] && old[$n]=$r
  done <<<"$before_in"

  if [ "$before_sp" != "$after_sp" ]; then
    echo "spine: ${before_sp:0:12} -> ${after_sp:0:12}"
    changed=1
  fi
  while IFS=$'\t' read -r n _ r _; do
    [ -n "$n" ] || continue
    o=${old[$n]:-}
    if [ "$o" != "$r" ]; then
      echo "$n: ${o:0:12} -> ${r:0:12}"
      changed=1
    fi
  done <<<"$after_in"
  [ "$changed" = 1 ] || echo "already up to date"
  commit_lock "$fdir"
}

# Unauthenticated GitHub API calls from nix are rate limited (HTTP 403); reuse the gh login when present.
use_gh_token() {
  case "${NIX_CONFIG:-}" in *access-tokens*) return 0 ;; esac
  command -v gh >/dev/null 2>&1 || return 0
  local t
  t=$(gh auth token 2>/dev/null) || return 0
  [ -n "$t" ] || return 0
  export NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG$'\n'}access-tokens = github.com=$t"
}

main() {
  # Global flags up to the subcommand.
  while [ $# -gt 0 ]; do
    case "$1" in
      --host)
        [ $# -ge 2 ] || die "--host needs a NAME"
        HOST_OPT=$2
        shift 2
        ;;
      --flake)
        [ $# -ge 2 ] || die "--flake needs a DIR"
        FLAKE_OPT=$2
        shift 2
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      -h | --help | help)
        usage
        exit 0
        ;;
      *) break ;;
    esac
  done

  if [ $# -eq 0 ]; then
    usage
    exit 0
  fi

  local cmd=$1
  shift
  use_gh_token
  case "$cmd" in
    dev | gc | test | status | switch | update)
      local a
      for a in "$@"; do
        if [ "$a" = -h ] || [ "$a" = --help ]; then
          "usage_$cmd"
          exit 0
        fi
      done
      "cmd_$cmd" "$@"
      ;;
    __platform-cmd) platform_cmd ;;
    *)
      echo "spine: unknown command '$cmd'" >&2
      usage >&2
      exit 2
      ;;
  esac
}

main "$@"
