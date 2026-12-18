# Dependency tree

Spine's flake inputs are the ROOT packs only. Each root is a mini-spine (flake-parts +
import-tree) that declares its own children as inputs and options. `hosts` imports roots
and keeps only secrets wiring and per-machine values. Cascade logic lives in the
dependent module, never in spine.

## The tree as built

```
spine
  nixpkgs, flake-parts, import-tree, home-manager      (infrastructure)
  tshmux              root
    vigil-tmux        programs.tshmux.vigil.enable   (bridge into programs."vigil-tmux")
  zshmul              root (no tshmux dependency; autostart is guarded by `command -v tshmux`)
  shmulvim            root
    djinn             programs.shmulvim.djinn.enable (bridge into programs.djinn)
  shmulcode           root
    gsd, rea          programs.shmulcode.{gsd,rea}.enable
    shmulsidian-pack  programs.shmulcode.shmulsidian.enable (MCP config)
  hermes-shmulsidian  root (nixosModules.default unchanged, plus .container and .general)
    shmulsidian-pack  SHARED leaf, same node as shmulcode's
```

`spine status --tree` prints the live version of this from `flake.lock`.

## The defaults rule

- The repo that defines an option sets its default with `default =` in the option
  declaration. No `mkDefault` there.
- Spine's suite layer (`modules/<pack>.nix`) is the ONLY layer with a literal
  `lib.mkDefault true` (and the suite-specific values such as the djinn model).
- Parent -> child bridges (`programs.gsd.enable = mkDefault (cfg.enable && cfg.gsd.enable)`)
  are the one sanctioned intermediate `mkDefault`: a plain assignment would make the
  child's own `enable` unwritable by hosts.
- hosts uses plain values; `mkForce` is the escape hatch.
- Removed as REDUNDANT (they restated the defining repo's default; proven value-identical
  by evaluation): tshmux `installPackage`, `setAsDefaultTmux`, `enableSessionRestore`,
  `clipboard.enable`; zshmul `enable` and the restated `extraPackages`; shmulvim `enable`
  and `clipboard.provider`. `checks.defaults-rule` flags their return.

## Compat surface (unchanged names, no renames)

| Surface | Status |
|---|---|
| `programs."vigil-tmux".*` | child namespace unchanged; `programs.tshmux.vigil.enable` is an extra switch |
| `programs.djinn.*` (incl. `api_key_file`) | unchanged; `programs.shmulvim.djinn.enable` is an extra switch |
| `programs.zshmul.{extraPackages,sessionVariables,extraInitContent}` | unchanged names and types |
| `programs.shmulcode.*`, `programs.shmulsidian.*` | unchanged; hosts keeps importing the pack module (double-import-safe `key`) |
| hermes-shmulsidian `nixosModules.default` and HM options | unchanged; new modules are separate outputs |
| old host spellings `programs."vigil-tmux".enable`, `programs.shmulcode.enable` | still disable the cascade (cascade check fixtures) |

`lib.mkRenamedOptionModule` is used only if an option is ever moved; none was.

## Reading `spine status --tree`

```
root
  spine  -  -
    shmulcode  286a41b  ok
      gsd  c6947ee  ok
      shmulsidian-pack  570ace1  ok
      nixpkgs -> nixpkgs
    hermes-shmulsidian  570ace1  ok
      shmulsidian-pack -> spine/shmulcode/shmulsidian-pack
```

Two spaces per level. Each node shows its short locked rev and `ok | behind | ?` (`?`:
remote unreachable; `-`: not a github node). `name -> path` is a `follows` edge or a node
already shown elsewhere (a shared leaf is shown once); `-> ?` is a follows path that does
not resolve. A depth guard of 10 and a visited set make cycles terminate. The exit status
is 0 even when offline. `spine status` itself lists one row per pack name found anywhere
under spine; `PACK_INPUTS` is only that display filter (it names rows, never relations).
Spine contains no dependency table; both views derive from lock edges.

## Adding a new child

Declare it in the PARENT root (its flake input, its option, its bridge). Never in spine:
`checks.roots-only` fails if spine's flake names a child. The weekly workflow picks the
new leaf up on its own because it derives its update paths from `flake.lock`.

## Shared leaf: follows

shmulsidian-pack is consumed by both shmulcode and hermes-shmulsidian. To keep one copy:

```nix
inputs."hermes-shmulsidian".inputs.shmulsidian-pack.follows = "shmulcode/shmulsidian-pack";
```

`tests/lock-single-node.sh check flake.lock shmulsidian-pack` (run by hand; it has a selftest) asserts the
lock holds exactly one shmulsidian-pack node.

## How nested updates work

Verified against real nix 2.35 by `tests/nested-update.sh` (offline scratch git repos):

- `nix flake update <root>` does NOT refresh the root's nested leaves; they only move to
  whatever the root's own `flake.lock` pins.
- `nix flake update <root>/<leaf>` does refresh the leaf.
- A path through a follows edge only prints a warning, exits 0 and changes nothing (the
  shared node is refreshed through its target path).

So `.github/workflows/update.yml` derives every NON-follows input path under the roots
(`tshmux`, `tshmux/vigil`, `shmulcode/gsd`, ...) from `flake.lock` with
`.github/nested-update-paths.jq` and passes them to `nix flake update`. Infrastructure
inputs (nixpkgs, home-manager, flake-parts, flake-utils, systems, import-tree, nixpkgs-lib)
are excluded; an empty derivation fails the step. `checks.update-workflow` pins the jq
program's output on a fixture and has negative controls for each rule.

Host-side `spine update` runs `nix flake update spine`: spine's lock is the freshness
authority, and leaves are refreshed by spine's weekly workflow through their roots.

## Proving a host unchanged

`tests/tree-parity.sh selftest|capture|compare` compares per-name derivation paths
before and after the restructure; the only accepted differences are listed in
`tests/tree-parity.allow` (exact names). Widening that list is a decision for the user.
