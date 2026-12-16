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

cmd_dev() { die "dev: not implemented"; }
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
cmd_test() { die "test: not implemented"; }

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
