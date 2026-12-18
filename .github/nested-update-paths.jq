# Input: flake.lock. Output: one `a/b/c` path per line for every NON-follows input
# edge below the root (roots and their leaves), sorted and unique. These are the
# arguments `nix flake update` needs to refresh nested leaves: updating a root alone
# only moves its leaves to whatever the root's own lock pins, and a path through a
# follows edge only warns (see tests/nested-update.sh). Infrastructure inputs are
# not refreshed individually; segments are restricted to [A-Za-z0-9._-].
. as $lock
| ["nixpkgs", "nixpkgs-lib", "flake-utils", "flake-parts", "systems", "home-manager", "import-tree"] as $infra
| def walk($node; $path; $d):
    if $d > 10 then empty
    else
      ($lock.nodes[$node].inputs // {}) | to_entries[]
      | select(.value | type == "string")
      | select(.key | IN($infra[]) | not)
      | select(.key | test("^[A-Za-z0-9._-]+$"))
      | .value as $child
      | ($path + [.key]) as $p
      | ($p | join("/"))
        , walk($child; $p; $d + 1)
    end;
  [walk($lock.root; []; 0)] | unique | .[]
