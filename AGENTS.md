# AGENTS.md

Bootstrap only. `VISION.md` owns product scope, precedence and non-goals; the
pages named below own their facts. If this file disagrees with an owner, the
owner wins and this file is the defect to fix.

## Required reads

- `.agents/skills/ocaml/SKILL.md` before any OCaml work.
- `.agents/skills/comment-discipline/SKILL.md` before writing, reviewing or
  trimming comments.

## Gate

On this host, use the environment block in `.agents/skills/ocaml/SKILL.md`
("Environment"), then run all four:

```bash
dune build @fmt
dune build @install
dune runtest --force
dune build @doc
```

`ocaml-docs/testing.md` owns what the gate pins and how to re-pin a golden you
meant to move. `CONTRIBUTING.md` owns the contribution workflow and review
rules.

## Where the authority lives

|Task|Owner|
|---|---|
|Product scope, precedence, non-goals|`VISION.md`|
|What the thing is, how to run it, user-facing summary|`README.md`|
|Contribution workflow, PR rules, test placement, review checklist|`CONTRIBUTING.md`|
|Toolchain, dune, mcp-kit and build traps|`.agents/skills/ocaml/SKILL.md`|
|Comment rules|`.agents/skills/comment-discipline/SKILL.md`|
|Capability boundary and grants|`lib/caps/README.md`|
|Module map and library direction|`ocaml-docs/architecture.md`|
|Gate pins and differential evidence|`ocaml-docs/testing.md`|
|Live evidence and recorded runs|`ocaml-docs/live-tests.md`, `live/README.md`|
|Configuration, flags and `--check` exit codes|`ocaml-docs/configuration.md`|
|Image, version labels and container contract|`ocaml-docs/container.md`|
|Deployment roles and secrets|`ocaml-docs/deploying.md`|
|Outbound endpoints|`ocaml-docs/egress.md`|
|Disk, logs and privacy|`ocaml-docs/privacy.md`|
|Exclusions, divergences and status labels|`ocaml-docs/divergences.md`|
|Frozen counts and names|`ocaml-tools/surface.expected`|
|Release and disclosure caveats|`SECURITY.md`|

## Invariants that are easy to miss

- The capability boundary is compile-time: a tool declares the authority its
  operations need, `Registry.add ~grant` supplies an abstract grant of exactly
  that kind, and grants are built in `lib/factory/`. Do not forge, match open,
  or call a raw operation.
- Comments state a constraint the code cannot state. No review IDs, plan history
  or restated code.
- No line-number cites anywhere: name the symbol or the page and section.
- Logs go to stderr only; stdout is the JSON-RPC channel. Event names are
  constants, values ride named fields, and exceptions become finite
  `Log.classify_exn` constants, never tracebacks or exception objects.
- An unset field never serialises as `null`.
- An unhonourable constraint is reported in the result's `notice`, not dropped.
- `dune-project` is the one version owner; never spell the release number
  anywhere else.
- A frozen name moves by changing the code, promoting the pin and justifying the
  move in the pull request body.
