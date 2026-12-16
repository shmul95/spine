# spine: local workflow CLI (dev, gc, test).
# No shebang: writeShellApplication adds it plus `set -euo pipefail`.
# Tests run this file as `bash cli/spine.sh`.

DRY_RUN=${SPINE_DRY_RUN:-0}
HOST_OPT=""
FLAKE_OPT=""

usage() {
  cat <<'EOF'
Usage: spine [global flags] <command> [args]

Commands:
  dev <name>   Clone input <name> into ~/.spine/<name> and build the host with it overridden
  gc           Remove clean, fully pushed clones under ~/.spine
  test         Build and activate the host without touching the boot entry

Global flags:
  --host NAME    Host to build (default: hostname)
  --flake DIR    Host flake directory (default: $SPINE_FLAKE, ./ if it has flake.nix, ~/Repositories/hosts)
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
  elif [ -f ./flake.nix ]; then
    d=.
  else
    d=$HOME/Repositories/hosts
  fi
  d=$(realpath -m -- "$d")
  [ -f "$d/flake.nix" ] || die "no flake.nix in '$d' (pass --flake DIR or set SPINE_FLAKE)"
  echo "$d"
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
  case "$cmd" in
    dev | gc | test)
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
