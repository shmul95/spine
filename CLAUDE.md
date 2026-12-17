<!-- GSD:project-start source:PROJECT.md -->
## Project

**spine**

`spine` is a new, standalone Nix flake distribution that replaces the current
`cabanashmul` repo's job as "the thing that wires the shmul95 ecosystem
together." It is a thin meta layer: it imports the ecosystem's tools
(`tshmux`, `zshmul`, `shmulvim`, `djinn.nvim`, `shmulcode`, `vigil.tmux`,
`hermes-shmulsidian`) and declares sane defaults, and nothing else. Host
config (`~/Repositories/cabanashmul`, to be renamed) imports `spine` plus its
own hardware/host-specific wiring and secrets. The result: one import gives a
user the whole reproducible terminal environment, with AI tooling that reads
shared state (the `shmulsidian` vault, secrets) but is not architecturally
privileged — it is one more thing the environment can compose in or out.

**Core Value:** The same workflow runs unmodified across heterogeneous machines (NixOS x86,
company Windows via WSL, Jetson Nano aarch64/Ubuntu) with zero per-machine
setup, because `spine` is hermetic and carries no host-specific or
dependency-cascade logic of its own.

### Constraints

- **Tech stack:** Nix flakes, flake-parts, import-tree (dendritic pattern,
  matching the existing ecosystem convention), Home Manager.
- **Dependency ownership:** `spine` must never contain cascade/dependency
  logic between tools — that knowledge belongs in each dependent tool's own
  module (e.g. `djinn.nvim`'s module reads `config.shmulvim.enable`).
- **No profiles.** Anything that varies by identity (GitHub account) is Git's
  job, not Nix's. Anything that varies by machine is local-only config, never
  shared/reproducible config.
- **No AI-privileged layer.** AI-touching tools (`djinn`, `shmulcode`,
  `hermes-shmulsidian`) are ordinary dependents distinguished only by reading
  shared state (vault/secrets) — not a named architectural band, not
  "AI-native" language anywhere in code or docs.
- **Compatibility:** supported systems `x86_64-linux` and `aarch64-linux`
  (Jetson Nano is aarch64); WSL runs as a Linux environment on top of Windows.
- **Breaking changes acceptable:** no third-party consumers yet (owner across
  own machines) — same posture as the `shmulcode` v2 rewrite.
- **Sequencing constraint:** org deletion is the last step, after all repo
  transfers and consumer lock updates — deleting first breaks every
  `github:cabanashmul/*` flake input still in use.
<!-- GSD:project-end -->

<!-- GSD:stack-start source:research/STACK.md -->
## Technology Stack

## Recommended Stack
### Core Technologies
| Technology | Version | Purpose | Why Recommended |
|------------|---------|---------|-----------------|
| Nix Flakes | current stable Nix (≥2.24) | Hermetic, reproducible unit of distribution | Already the ecosystem's packaging unit (`tshmux`, `zshmul`, `shmulvim`, `cabanashmul` are all flakes); no alternative considered |
| `nixpkgs` | `github:NixOS/nixpkgs/nixos-unstable` | Package set + module system (`lib`) | Already pinned by every sibling tool and by `cabanashmul`; keeps `spine` on the same channel as everything it aggregates, avoiding eval-time version skew |
| `flake-parts` | `github:hercules-ci/flake-parts` (`main`, rolling — last pushed 2026-11-01, no tagged releases to pin) | Module-system layer over flake outputs; gives `perSystem`/`flake` split and the reusable-module registry `spine` needs | Already the ecosystem's chosen composition layer (per PROJECT.md constraints and `cabanashmul/flake.nix`). Confirmed still actively maintained (HIGH, verified via GitHub API `pushed_at` 2026-11-01) |
| `import-tree` | **`github:denful/import-tree`** (`main`, last pushed 2026-10-12) | Recursively auto-imports every `.nix` file under a directory as a flake-parts module | This is the de facto import mechanism for the dendritic pattern. **Important 2026 update:** the project moved from `vic/import-tree` to `denful/import-tree` — `github.com/vic/import-tree` now returns a verified `301` redirect to `github.com/denful/import-tree` (checked live 2026-11-13). `cabanashmul/flake.nix` still pins `github:vic/import-tree`; **spine should pin the canonical `github:denful/import-tree` directly** rather than rely on GitHub's redirect resolving correctly inside Nix's fetcher indefinitely |
| `home-manager` | `github:nix-community/home-manager` (`master` branch — tracks `nixpkgs-unstable`, which is what `nixos-unstable` is built from) | Produces the actual user-environment configuration that `spine`'s modules target | Standard pairing: `home-manager`'s `master` branch is the documented unstable-tracking branch, matching `nixos-unstable`. Already the convention in every sibling tool's flake |
### Supporting Libraries
| Library | Version | Purpose | When to Use |
|---------|---------|---------|-------------|
| `flake-parts.flakeModules.modules` | bundled with `flake-parts` (`extras/modules.nix`) | Provides the official `flake.modules.<class>.<name>` registry option (`lazyAttrsOf (lazyAttrsOf deferredModule)`) | Import explicitly — it is **not** one of flake-parts' `builtinModules`, it lives under `extraModules.modules` and must be added via `imports = [ inputs.flake-parts.flakeModules.modules ];`. **Use this instead of hand-rolling a custom registry option** (verified by reading the real source: `hercules-ci/flake-parts/extras/modules.nix` and `extras/flakeModules.nix`, 2026-11-13) |
| `nixpkgs.lib` (`mkOption`, `mkIf`, `mkDefault`, `mkEnableOption`, `assertions`) | bundled with `nixpkgs` | The actual mechanism for cascading-disable: dependent modules read `config.programs.<dep>.enable` and default their own `enable` to it | This is what makes "spine has zero cascade logic" possible — the module system, not a library, resolves cross-module option reads. No external dependency needed; it ships with every Home Manager module already |
| `flake-parts.flakeModules.partitions` | bundled with `flake-parts` (`extras/partitions.nix`) | Lets heavy/optional flake inputs (e.g. `hermes-agent`, `hermes-shmulsidian`) be evaluated lazily so they don't bloat every consumer's `flake.lock`/closure | **Defer for v1.** Only adopt if closure size or lock-file bloat becomes a real problem on the Jetson Nano — do not add this complexity speculatively (MEDIUM confidence — this is a known pattern documented in a 2026 community blog post on the "bubblebox" distribution flake, not something PROJECT.md asks for) |
### Development Tools
| Tool | Purpose | Notes |
|------|---------|-------|
| `nix flake check` | Verifies `spine` evaluates on both target systems | PROJECT.md requires this pass on `x86_64-linux` and `aarch64-linux` — set `systems = [ "x86_64-linux" "aarch64-linux" ]` in the `mkFlake` call so `perSystem` (and any checks) run for both |
| Per-system eval smoke-check (recommended pattern) | Catch aarch64-specific breakage (Jetson Nano) before it reaches hardware | Add a `perSystem.checks.spine-eval` that builds a throwaway `home-manager.lib.homeManagerConfiguration` using `spine`'s own `homeManagerModules.default` for that system's `pkgs`. This is the only way `nix flake check` will actually exercise aarch64 package resolution, since Home Manager modules themselves are system-agnostic until instantiated (MEDIUM confidence — inferred from flake-parts' documented `perSystem`/`systems` mechanics, not an explicitly documented "dendritic" idiom) |
| `nixfmt-rfc-style` | Formatting | Became nixpkgs' own canonical formatter; reasonable default if `spine` wants a formatter at all. Not required by any project constraint — optional (MEDIUM confidence, general 2026 ecosystem convention, not verified against this project) |
## Installation
# spine/flake.nix inputs (illustrative, not literal Nix syntax)
# ecosystem tool inputs, each with inputs.nixpkgs.follows = "nixpkgs"
## Alternatives Considered
| Recommended | Alternative | When to Use Alternative |
|-------------|-------------|--------------------------|
| `flake-parts` | `flake-utils` / raw flake attrsets | `flake-utils` is fine for a single leaf tool flake that just needs per-system `packages`/`devShells` (shmulvim's own flake uses it today, and that's fine — it never needs a cross-tool registry). `spine`'s entire job is aggregation across many modules, which needs flake-parts' module system; flake-utils has no equivalent |
| `import-tree` | Manual `imports = [ ... ]` list in `flake.nix` | Manual lists are acceptable only when the file count is tiny and static. `spine` is explicitly meant to grow (more tools over time) without touching `flake.nix` — import-tree is what makes "add a file, it's picked up" true, matching the existing `cabanashmul` convention |
| `flake-parts.flakeModules.modules` registry (`flake.modules.homeManager.<name>`) | Custom submodule registry (what `cabanashmul/public/_options.nix` does today: `options.flake.cabanashmul.homeModules`) | The custom approach works and is proven in `cabanashmul`, but it is bespoke code `spine` would have to maintain forever. Use the custom pattern only if you need registry semantics the official `flake.modules` option doesn't support (none identified here) |
| Hand-rolled "spine owns zero cascade logic" (plain HM options + `config.<tool>.enable` reads) | `denful/den` (aspect/entity/policy framework) | `den` is a legitimate, actively-promoted framework for exactly this ecosystem (aspects, entities, policies, quirks), but it imposes its own host/entity/policy abstraction. PROJECT.md explicitly keeps host concerns out of `spine` and wants it "thin" — adopting `den` would import a second architecture's vocabulary into a project whose whole point is to *reduce* architectural surface. Reconsider only if `spine` later needs to manage many hosts/users itself, which is explicitly out of scope |
## What NOT to Use
| Avoid | Why | Use Instead |
|-------|-----|-------------|
| `github:vic/import-tree` (old input URL) | Confirmed 301-redirects to `github:denful/import-tree` as of 2026-11-13 — relying on the redirect inside Nix's GitHub fetcher is an avoidable fragility for a brand-new flake | Pin `github:denful/import-tree` directly |
| Conditional/branching imports in the aggregator (e.g. `lib.optionals cab.enabledTools.djinn [ ... ]`, or any "which tools are on" table in `spine`) | This is exactly the cascade/dependency logic PROJECT.md forbids `spine` from owning — it recreates a god-table the moment a second tool depends on a third | Always import every tool aspect **unconditionally** into the registry; let each tool's own `options.programs.<tool>.enable` (with `mkIf cfg.enable` in its `config`) do the gating. The host "subtracts" a tool by setting `programs.<tool>.enable = false;` after importing `spine.homeManagerModules.default` — no spine-side subtraction API needed |
| `agenix` / `sops-nix` / any secrets-management flake input in `spine` | PROJECT.md scopes secrets wiring to the host layer, not distribution | Host config (`cabanashmul`, renamed) adds `agenix` itself, after importing `spine` |
| A `profiles/`-style multi-identity Nix module (what `cabanashmul/public/_builder.nix` does today with `CABANASHMUL_PROFILE`/`activeProfile`) | PROJECT.md has already decided this is a Git concern (`includeIf`), not a Nix one — there is no stack recommendation here because there should be no code here | Delete; don't port `_options.nix`'s `profiles`/`defaultProfile`/`context` options into `spine` at all |
| Bespoke per-tool `flake.cabanashmul.*` option namespace | Not recognizable outside this one repo; duplicates what `flake-parts.flakeModules.modules` already gives you for free | `flake.modules.homeManager.<name>` (see Supporting Libraries) |
## Stack Patterns by Variant
- The *dependent* flake (`djinn.nvim`) — not `spine` — takes the dependency (`shmulvim`) as its own flake input, and its `homeManagerModules.default` imports the dependency's `homeManagerModules.default` as part of itself.
- The dependent's module reads `config.programs.shmulvim.enable` directly (same merged `config`, no flake-level coupling needed — this is ordinary Nix module-system behavior: any imported module can reference any option in the shared `config`, HIGH confidence, foundational and unchanged).
- Set the dependent's own `enable` option's `default` to the dependency's `enable` value (e.g. `default = config.programs.shmulvim.enable;`) so disabling the dependency cascades to disabling the dependent automatically, and add an `assertions` entry if someone force-enables the dependent while the dependency is off.
- This is *why* `spine` can stay thin: cascade knowledge lives entirely inside `djinn.nvim`'s own module, never in `spine`.
- `djinn.nvim`'s flake must pin `shmulvim.inputs.nixpkgs.follows = "nixpkgs"` **and**, when consumed by `spine`, `spine` should set `djinn.inputs.shmulvim.follows = "shmulvim"` (matching input names) so the `shmulvim` module `spine` imports directly and the one `djinn.nvim` pulls in transitively resolve to the *same* module value — avoiding duplicate/conflicting option definitions.
- Reach for `flake-parts.flakeModules.partitions` to move those inputs into a nested, lazily-evaluated partition — but only once this is an observed problem, not preemptively.
## Version Compatibility
| Package A | Compatible With | Notes |
|-----------|-----------------|-------|
| `nixpkgs/nixos-unstable` | `home-manager@master` | `master` is home-manager's documented unstable-tracking branch; this is already the pairing used by every sibling tool and by `cabanashmul` |
| `flake-parts@main` | any current `nixpkgs-lib` | No tagged releases exist (rolling `main`); pin via `flake.lock` as usual, re-`nix flake update flake-parts` periodically |
| `flake-parts.flakeModules.modules` | `flake-parts@main` | Bundled in the same repo (`extras/modules.nix`), no separate version to track |
| `import-tree@denful/import-tree` | any flake-parts/home-manager/NixOS module tree | Pure recursive-import utility, version-agnostic; last pushed 2026-10-12 |
| Every ecosystem tool input (`tshmux`, `zshmul`, `shmulvim`, `djinn`, `shmulcode`, `vigil.tmux`, `hermes-shmulsidian`) | `nixpkgs.follows = "nixpkgs"` | Required on every input to keep a single `nixpkgs` evaluation across the whole aggregate — already the established convention in `cabanashmul/flake.nix`, carry it forward unchanged |
## Sources
- `hercules-ci/flake-parts` GitHub repo, read directly 2026-11-13: `flake.nix`, `extras/modules.nix`, `extras/flakeModules.nix` — confirms `flake.modules.<class>.<name>` registry and that it's an opt-in extra (HIGH confidence, primary source)
- `github.com/vic/import-tree` → live `curl -I` redirect check 2026-11-13: confirmed `301` to `github.com/denful/import-tree` (HIGH confidence, verified directly)
- GitHub API `pushed_at` checks (2026-11-13) for `hercules-ci/flake-parts` (2026-11-01), `denful/import-tree` (2026-10-12), `nix-community/home-manager` (2026-11-10) — all actively maintained (HIGH confidence)
- [The Dendritic Pattern with flake-parts — nix-book](https://saylesss88.github.io/flakes/dendritic_flake_parts.html) — dendritic conventions overview (MEDIUM, community source, cross-checked against primary flake-parts source above)
- [Exploring the Dendritic Nix Pattern — britter.dev](https://britter.dev/blog/2026/05/11/exploring-the-dendritic-nix-pattern/) — perSystem/flake split, interface-aspects for cross-cutting deps, partitions for lazy heavy inputs (MEDIUM, single blog source, but directly consistent with flake-parts primary docs)
- [denful/import-tree README](https://github.com/denful/import-tree) (fetched via raw.githubusercontent.com) — current usage examples, `/_`-prefix exclusion convention (HIGH, primary source)
- [denful/den](https://github.com/denful/den) — aspect/entity/policy framework, evaluated and explicitly rejected for this project's scope (MEDIUM, single-source README summary)
- [Dendrix — Dendritic Nix](https://dendrix.denful.dev/Dendritic.html) — community documentation on the `flake.modules.<class>.<aspect>` registry and aspect-naming conventions (MEDIUM, community docs site)
- Local repo reads: `/home/shmul95/Repositories/cabanashmul/flake.nix`, `public/_options.nix`, `public/_builder.nix`, `public/djinn.nix`, `public/shmulvim.nix`; `/home/shmul95/Repositories/shmulvim/flake.nix`, `home-manager.nix` — existing-convention baseline (HIGH, primary/first-party)
<!-- GSD:stack-end -->

## nixos class

`flake.spine.nixosModules` is a per-tool registry; `nixosModules.default` only imports its
values (today: hermes-shmulsidian's own nixosModule) and never names a tool. Spine sets no
config for this class (no hardware, services, secrets, cascade). Hosts pair modules a tool
needs, e.g. hermes-agent's nixosModule, themselves; `checks.nixos-class` does the same in a
fixture. `checks.no-secret-refs` bans agenix/age.secrets/sops in modules/*.nix except checks.nix.

## settings composer

A generic registry of JSON settings fragments for one shared agent settings file. A pack (or a
host) contributes a fragment; spine names no pack and never enables the composer itself (hosts
do). Module: `modules/settings-composer.nix`, merge core `_settings-merge.nix`, installer
`_settings-install.nix`.

| Option (`programs.agentConfig`) | Default | Meaning |
|---|---|---|
| `enable` | `false` | off writes nothing and touches nothing |
| `settings` | `{}` | fragment name -> JSON attrset |
| `userOverrides` | `{}` | applied last, may override any key silently |
| `mergeKeys` | `[]` | top-level keys deep-merged: attrsets recursively, lists concatenated |
| `configDir` | `.claude` | relative to the home directory |

Merge: fragments in lexicographic order of fragment name, then `userOverrides`. A top-level key set
by two fragments fails evaluation with an assertion naming the key and both fragments, unless the
key is in `mergeKeys`. Enabled with no fragments renders `{}` merged with `userOverrides`.

Write: `home.activation.spineSettings` runs `spine-settings-install`, which installs
`<configDir>/settings.json` as a REAL file (atomic rename, never `home.file`), so the client can
still edit it. The sha256 of the last write lives in `<configDir>/.spine-settings.sha256`; if the
current file differs from it (or no hash is recorded), it is first copied to
`settings.json.user-edit-<timestamp>.<pid>`. Identical content is a no-op; a symlink at the target
is replaced, never written through. WARNING: the JSON passes through the world-readable Nix store,
so fragments must never carry credentials.

Tests: `checks.settings-composer` (eval), `checks.settings-composer-activation` (installer in a
temp HOME), `checks.settings-composer-audit` (grep gate: no pack or secret-tooling names in the
composer files; default enable is false), and `tests/claude-reads-settings.sh` (manual probe with
the real `claude --settings`; needs the existing login, hashes `~/.claude/settings.json` before and
after).

## spine CLI

`spine` is a local workflow CLI for iterating on an ecosystem input against a host flake.
Source: `cli/spine.sh`, packaged by `modules/cli.nix` as `packages.<system>.spine` (also
`apps.<system>.spine`). Tests: `cli/tests/*.sh`, run by `checks.cli`.

Commands:

- `spine dev <name> [--activate]`: resolve input `<name>` from the host flake lock, clone it
  over ssh into `$SPINE_HOME/<name>` (reused if present, never pulled), then build the host
  with `--override-input <name> path:<clone>`. `--activate` turns the build into a test.
  `<name>` may be `hosts`: the clone is then the flake to build, with no override.
- `spine gc`: remove clones under `$SPINE_HOME` that are clean and fully pushed. Dirty,
  unpushed or non-git directories are kept and listed; exit 1 if anything was kept.
- `spine test [--override-input NAME DIR]...`: build and activate the host without touching
  the boot entry.

Flags: `--host NAME`, `--flake DIR`, `--dry-run` (print each command instead of running it).
Env: `SPINE_PLATFORM` (nixos | darwin | home-manager, default detected), `SPINE_FLAKE`
(default host flake directory), `SPINE_HOME` (clone dir, default `~/.spine`),
`SPINE_DRY_RUN` (1 = `--dry-run`).

Platform dispatch:

| Platform | Command | `spine test` |
|----------|---------|--------------|
| nixos | `nixos-rebuild` | `nixos-rebuild test --sudo` (boot entry unchanged) |
| home-manager | `home-manager` | `home-manager build`, then run `<result>/activate` |
| darwin | `darwin-rebuild` | unsupported (no test mode); use `spine dev` to build only |

Flake references are always `path:DIR#HOST` (never a bare directory), so uncommitted and
untracked files in the host flake and the clones are seen by the build.

The CLI does not bundle `nixos-rebuild`, `home-manager` or `darwin-rebuild`: it calls the
ones on PATH. `status`, `update` and `switch` are part of it too (Phase 12); see
"Pack update automation" below.
The CLI and `modules/cli.nix` carry no secret tooling; `checks.no-secret-refs` covers
`modules/cli.nix`, and `cli/` is covered by a grep gate (see the phase 04.1 plan 05).

<!-- GSD:conventions-start source:CONVENTIONS.md -->
## Conventions

Conventions not yet established. Will populate as patterns emerge during development.
<!-- GSD:conventions-end -->

<!-- GSD:architecture-start source:ARCHITECTURE.md -->
## Architecture

Architecture not yet mapped. Follow existing patterns found in the codebase.
<!-- GSD:architecture-end -->

<!-- GSD:skills-start source:skills/ -->
## Project Skills

No project skills found. Add skills to any of: `.claude/skills/`, `.agents/skills/`, `.cursor/skills/`, `.github/skills/`, or `.codex/skills/` with a `SKILL.md` index file.
<!-- GSD:skills-end -->

<!-- GSD:workflow-start source:GSD defaults -->
## GSD Workflow Enforcement

Before using Edit, Write, or other file-changing tools, start work through a GSD command so planning artifacts and execution context stay in sync.

Use these entry points:
- `/gsd-quick` for small fixes, doc updates, and ad-hoc tasks
- `/gsd-debug` for investigation and bug fixing
- `/gsd-execute-phase` for planned phase work

Do not make direct repo edits outside a GSD workflow unless the user explicitly asks to bypass it.
<!-- GSD:workflow-end -->



<!-- GSD:profile-start -->
## Developer Profile

> Profile not yet configured. Run `/gsd-profile-user` to generate your developer profile.
> This section is managed by `generate-claude-profile` -- do not edit manually.
<!-- GSD:profile-end -->

## pack composition (gsd, rea)

The `gsd` (github:shmul95/get-shmul-done) and `rea` (github:shmul95/rea-pack) packs are
inputs of spine AND of shmulcode. `flake.nix` collapses them with
`shmulcode.inputs.gsd.follows = "gsd"` / `shmulcode.inputs.rea.follows = "rea"`, and the
packs follow spine's nixpkgs, home-manager and flake-parts (import-tree is not followed).

- `nix flake update gsd` (or `rea`) here updates spine and shmulcode in one lock.
  To hold one pack back, pin that input's url.
- shmulcode owns the cascade: `programs.shmulcode.{gsd,rea}.enable` turn on
  `programs.gsd` / `programs.rea`. Spine has NO enable logic for either pack;
  `checks.<system>.compose-audit` greps `modules/*.nix` (not `checks*`) for
  `programs.(gsd|rea)`, `shmulcode.(gsd|rea)` and `(gsd|rea).enable`. Bare mentions
  (comments, `spine update` reporting) are fine; exceptions go in `auditAllow`.
- Spine never enables the settings composer. The host sets `programs.agentConfig.enable`
  (the gsd pack asserts if the composer module is missing).
- `checks.<system>.shmulcode-compose` runs spine's real composer and installer against
  shmulcode's options: gsd on renders `statusLine`/`hooks`, off renders `{ }`, and the
  installer removes them on flip without a user-edit backup.
- Bump order: shmulcode's pack composition is unpushed until the user pushes it.
  Until the lock points at that shmulcode, `shmulcode-compose` fails by design (the
  option does not exist) and the follows lines only warn. Push shmulcode, run
  `nix flake update shmulcode`, then push spine. Verify beforehand with
  `--override-input shmulcode path:<worktree> --no-write-lock-file`, never commit a path lock.

## Pack update automation

Update chain (agents never dispatch or run any of it):

```
pack bump.yml (candidate -> verify -> publish)
  -> spine .github/workflows/update.yml (weekly lock refresh PR/commit)
  -> `spine update` in the hosts clone (moves spine's lock entry in hosts)
  -> user reviews, commits and pushes hosts
  -> `spine switch`
```

Commands (all in `cli/spine.sh`, tests in `cli/tests/*.sh`):

- `spine status [--short] [--lock FILE]`: locked revs of spine's pack inputs vs the latest
  remote tag/head. `--short` prints one line (`spine: ok`, `spine: N behind`, `spine: ?`).
- `spine update [--repo DIR] [--switch] [--dry-run]`: runs `nix flake update spine --flake DIR`
  in the hosts clone and prints `old12 -> new12` per changed pack. It never commits or pushes;
  `--switch` chains `switch` only if flake.lock is committed and pushed.
- `spine switch [--local] [--dry-run]`: refuses a dirty tree, unpushed commits or a non-git
  clone; builds from the pushed remote (local HEAD must equal the remote head). `--local`
  builds from the clone offline.
- Env: `SPINE_HOST` (host name, else `--host`, else `hostname`), `SPINE_GITHUB_BASE`
  (tests only: redirects remote lookups to a fake remote).

Granularity is all-or-nothing: `nix flake update spine` also moves spine's transitive inputs
(verified in 12-04 on a temp copy of hosts: spine's own rev, shmulcode, shmulvim, tshmux
moved; gsd and rea appeared), so every pack under spine refreshes together. Escape hatch:
pin the input in spine's `flake.nix`, e.g.
`gsd.url = "github:shmul95/get-shmul-done/<rev>";`, push spine, then in hosts run
`nix flake update spine` (the pin then holds that pack back).

Statusline recipe (documentation only, wired for nobody). A host that wants the status in
the Claude statusline sets a settings fragment through the composer:

```nix
programs.agentConfig.settings.spine-status.statusLine = {
  type = "command";
  command = "spine status --short";
};
```

(`settings` is keyed by fragment name; `spine-status` is arbitrary. If gsd's own statusline fragment is on,
the two collide and the host must pick one.) It prints only public revs/tags.

GSD replacement: the generated gsd pack wires no `gsd-check-update` hook, and its `gsd-update`
skill is the Nix substitute naming `nix flake update`. Verified by building the locked gsd
output: `bash tests/gsd-update-surface.sh` (prints OK; includes a negative control). The
hook script files still ship in the store output but are unwired and inert. The substitute
text still says "once available, `spine update`"; fixing that wording in get-shmul-done is a
recorded follow-up, not done here.

Follow-ups (not in spine):

- hosts: `system.configurationRevision = self.rev or self.dirtyRev` in mkHost; re-export the
  new CLI from hosts (unpushed); the real `spine switch` UAT on the laptop.
- get-shmul-done `scripts/bump.sh`: the hash `sed` uses `/` as delimiter and breaks on
  hashes containing `/` (recorded, not fixed).
- Spine holds no gsd/rea enable logic; `compose-audit` stays green.
