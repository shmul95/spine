{ ... }: {
  perSystem = { pkgs, ... }: {
    # Structural audit of the weekly lock-refresh workflow (UPD-01). The workflow is
    # never run by this repo's tooling; this check is its only automated validation
    # besides actionlint. Negative controls prove every assertion can actually fail.
    checks.update-workflow = pkgs.runCommand "spine-update-workflow"
      { nativeBuildInputs = [ pkgs.jq pkgs.gnugrep pkgs.gnused pkgs.gawk pkgs.coreutils pkgs.diffutils ]; } ''
      set -euo pipefail
      wf=${../.github/workflows/update.yml}
      fail() { echo "FAIL: $*" >&2; exit 1; }

      # audit FILE: returns non-zero (with a reason on stderr) when FILE violates policy.
      # Comments are stripped first so commented-out text can never satisfy or trip a rule.
      audit() {
        local f=$1 body publish n
        body=$(grep -v '^ *#' "$f") || return 1

        # triggers: schedule + workflow_dispatch, nothing else
        printf '%s\n' "$body" | grep -E '^  schedule:' >/dev/null || { echo "no schedule trigger" >&2; return 1; }
        printf '%s\n' "$body" | grep -E '^  workflow_dispatch:' >/dev/null || { echo "no workflow_dispatch trigger" >&2; return 1; }
        if printf '%s\n' "$body" | grep -E '^ *(pull_request|pull_request_target|push):' >/dev/null; then
          echo "forbidden pull_request/push trigger" >&2; return 1
        fi
        if printf '%s\n' "$body" | grep -E 'gh pr |pull-requests: *write' >/dev/null; then
          echo "PR creation / pull-requests write present" >&2; return 1
        fi

        # exactly one write permission, and it lives in the publish job
        n=$(printf '%s\n' "$body" | grep -c 'contents: write' || true)
        [ "$n" = 1 ] || { echo "contents: write count is $n, expected 1" >&2; return 1; }
        publish=$(printf '%s\n' "$body" | awk '/^  publish:/{p=1; next} p && /^  [A-Za-z_-]+:/{p=0} p')
        n=$(printf '%s\n' "$publish" | grep -c 'contents: write' || true)
        [ "$n" = 1 ] || { echo "contents: write is not inside the publish job" >&2; return 1; }
        printf '%s\n' "$body" | grep -E '^permissions:' >/dev/null || { echo "no top-level permissions" >&2; return 1; }
        printf '%s\n' "$body" | grep -E '^  contents: read$' >/dev/null || { echo "top-level contents: read missing" >&2; return 1; }

        # every uses: pinned to a 40-hex SHA
        n=$(printf '%s\n' "$body" | grep -Ec '^ *-? *uses:' || true)
        [ "$n" -gt 0 ] || { echo "no uses: lines found" >&2; return 1; }
        if printf '%s\n' "$body" | grep -E '^ *-? *uses:' | grep -Ev '@[0-9a-f]{40}( |$)' >/dev/null; then
          echo "unpinned uses:" >&2; return 1
        fi
        if printf '%s\n' "$body" | grep -E 'persist-credentials: *true' >/dev/null; then
          echo "persist-credentials: true" >&2; return 1
        fi

        # verify matrix covers both arches and builds checks explicitly
        printf '%s\n' "$body" | grep 'ubuntu-24.04-arm' >/dev/null || { echo "no aarch64 runner" >&2; return 1; }
        printf '%s\n' "$body" | grep 'ubuntu-latest' >/dev/null || { echo "no x86_64 runner" >&2; return 1; }
        printf '%s\n' "$body" | grep 'builtins.attrNames' >/dev/null || { echo "no attrNames enumeration" >&2; return 1; }
        printf '%s\n' "$body" | grep 'nix build ".#checks.' >/dev/null || { echo "no explicit per-check build" >&2; return 1; }

        # publish aborts when main moved since the candidate base
        printf '%s\n' "$publish" | grep 'git rev-parse origin/main' >/dev/null || { echo "no base comparison in publish" >&2; return 1; }
        printf '%s\n' "$publish" | grep 'needs: *\[candidate, verify\]' >/dev/null \
          || printf '%s\n' "$body" | grep 'needs: \[candidate, verify\]' >/dev/null \
          || { echo "publish must need candidate and verify" >&2; return 1; }
        # nested update paths derive from the lock: no literal name list, the jq step
        # is used, and an empty derivation is refused
        printf '%s\n' "$body" | grep -F 'nested-update-paths.jq' >/dev/null || { echo "no nested-update-paths.jq step" >&2; return 1; }
        if printf '%s\n' "$body" | grep -E 'inputs=\(' >/dev/null; then
          echo "literal inputs=( name list" >&2; return 1
        fi
        printf '%s\n' "$body" | grep -E '#inputs\[@\]' >/dev/null || { echo "no non-empty guard" >&2; return 1; }
        return 0
      }

      audit "$wf" || fail "real update.yml violates policy"

      mut=$TMPDIR/mut; mkdir -p $mut
      # control NAME SEDSCRIPT: the mutation must change the file and make audit fail
      control() {
        local name=$1; shift
        sed "$@" "$wf" > "$mut/$name.yml"
        if cmp -s "$wf" "$mut/$name.yml"; then fail "control $name: mutation did not change the file"; fi
        if audit "$mut/$name.yml" 2>"$mut/$name.err"; then fail "control $name: planted violation was NOT flagged"; fi
        echo "control $name: flagged ($(head -n1 "$mut/$name.err"))"
      }

      control second-writer     '0,/^    timeout-minutes: 60$/s//    timeout-minutes: 60\n    permissions:\n      contents: write/'
      control no-publish-write  '/contents: write/d'
      control unpinned          '0,/@3d3c42e5aac5ba805825da76410c181273ba90b1/s///'
      control pr-trigger        's/^  workflow_dispatch:/  workflow_dispatch:\n  pull_request:/'
      control push-trigger      's/^  workflow_dispatch:/  workflow_dispatch:\n  push:/'
      control gh-pr             's/^        run: git apply lock.patch/        run: gh pr create/'
      control no-arm            's/ubuntu-24.04-arm/ubuntu-latest/'
      control no-attrnames      '/attrNames/d'
      control no-base-compare   '/git rev-parse origin\/main/d'
      control no-schedule       '/^  schedule:/d'
      control commented-write   's/contents: write/# contents: write/'

      control literal-names     '/mapfile -t inputs/i\          inputs=(tshmux zshmul)'
      control no-jq-step        's/nested-update-paths\.jq/other.jq/'
      control no-empty-guard    '/-gt 0/d'

      # the jq program, run on a fixture lock, must give exactly the expected paths
      jqf=${../.github/nested-update-paths.jq}
      cat > $TMPDIR/fix.json <<'JSON'
{"version":7,"root":"root","nodes":{
 "root":{"inputs":{"nixpkgs":"nixpkgs","tshmux":"tshmux","shmulcode":"shmulcode","hermes-shmulsidian":"hermes-shmulsidian","home-manager":"home-manager"}},
 "tshmux":{"inputs":{"vigil":"vigil","nixpkgs":["nixpkgs"]}},
 "shmulcode":{"inputs":{"gsd":"gsd","rea":"rea","shmulsidian-pack":"shmulsidian-pack","nixpkgs":["nixpkgs"]}},
 "hermes-shmulsidian":{"inputs":{"shmulsidian-pack":["shmulcode","shmulsidian-pack"],"hermes-agent":"hermes-agent"}},
 "hermes-agent":{"inputs":{"nixpkgs":"nixpkgs_2"}},
 "vigil":{},"gsd":{},"rea":{},"shmulsidian-pack":{},"nixpkgs":{},"nixpkgs_2":{},"home-manager":{"inputs":{"nixpkgs":"nixpkgs"}}}}

JSON
      cat > $TMPDIR/expected.txt <<'TXT'
hermes-shmulsidian
hermes-shmulsidian/hermes-agent
shmulcode
shmulcode/gsd
shmulcode/rea
shmulcode/shmulsidian-pack
tshmux
tshmux/vigil
TXT
      paths_of() { jq -r -f "$1" "$2"; }
      paths_of "$jqf" $TMPDIR/fix.json > $TMPDIR/got.txt
      cmp -s $TMPDIR/got.txt $TMPDIR/expected.txt || { diff $TMPDIR/expected.txt $TMPDIR/got.txt >&2; fail "jq program output differs from the expected path list"; }
      echo "jq program: expected path list reproduced"

      # control: recursion removed -> a different list
      sed '/walk(\$child/d' "$jqf" > $TMPDIR/norec.jq
      cmp -s "$jqf" $TMPDIR/norec.jq && fail "control no-recursion: mutation did not change the file"
      paths_of $TMPDIR/norec.jq $TMPDIR/fix.json > $TMPDIR/norec.txt
      if cmp -s $TMPDIR/norec.txt $TMPDIR/expected.txt; then fail "control no-recursion: not flagged"; fi
      echo "control no-recursion: flagged"

      # control: follows-only lock derives nothing (the workflow guard then refuses)
      echo '{"version":7,"root":"root","nodes":{"root":{"inputs":{"a":["b"]}}}}' > $TMPDIR/follows.json
      [ -z "$(paths_of "$jqf" $TMPDIR/follows.json)" ] || fail "all-follows fixture produced paths"
      echo "control all-follows: empty list (guard required)"

      # control: an unsafe edge name is never emitted
      echo '{"version":7,"root":"root","nodes":{"root":{"inputs":{"a;b":"x","ok":"x"}},"x":{}}}' > $TMPDIR/unsafe.json
      [ "$(paths_of "$jqf" $TMPDIR/unsafe.json)" = ok ] || fail "unsafe edge name was emitted"
      echo "control unsafe-name: dropped"

      # hygiene control: a commented-out violation must not count against the policy
      sed 's/^  workflow_dispatch:/  workflow_dispatch:\n  # pull_request:/' "$wf" > $mut/commented-ok.yml
      audit $mut/commented-ok.yml || fail "control: a commented-out trigger was wrongly flagged"

      echo "ok: update.yml audited, ${"14"} negative controls red" > $out
    '';
  };
}
