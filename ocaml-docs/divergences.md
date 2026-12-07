# What this port does differently

Read this before moving a deployment from the Python implementation to the OCaml
one. The tool surface is the same; the runtime, the extraction backend and two
config keys are not. Every claim here names a symbol in this tree, and the
differences the differential corpus exercises are pinned by goldens, not by
prose.

## Status labels are governed

This port is a **production candidate**, with the exclusions disclosed on
this page: no PDF page text (measured, not incidental); the extraction backend
is this port's own `stdlib` reader and `trafilatura` is refused by name; live
verification covers only the keyless names and two fetch cases, and every keyed
name is announced untested; and there is no outbound proxy. Calling the port a
*limited production release* is a maintainer decision, not a branch one, and it
carries the PDF exclusion with the label. "Full behavioural parity" is not a
claim this tree may make while that exclusion stands.

## Same surface, one guard for both trees

The three MCP tools and their parameters, the three `POST /api/v1/…` routes, the
four operational routes, the three client verbs, the ten server flags, the
eighteen provider names, every config key and the thirty-seven usage-journal
fields are identical. `ocaml-tools/surface.ml` prints that manifest in the body format
the freeze is written in, and `ocaml-tools/surface.expected` pins the full OCaml
rendering: a `runtest` rule re-renders the manifest and diffs it against that golden, so
a name that moves in this tree's code without moving its manifest fails the build.
A Python deployment printed the same names from its own manifest; the two were
held to one manifest, not diffed against each other at build time.

## One binary, one process

| Python deployment | This port |
| --- | --- |
| CPython + FastMCP + uvicorn + httpx | one native binary, `seekwright` |
| uvicorn's server loop, per-request worker semantics | one Eio event loop, one process, fibers |
| `pip`/`uv` install, interpreter and site-packages on disk | the binary plus `gmp` and `ca-certificates` in the image |
| stdio and streamable HTTP over uvicorn | stdio over `mcp-kit.stdio`, HTTP over `cohttp-eio` |

The HTTP path drains on SIGTERM/SIGINT under `Server.drain_grace_seconds` (10s):
accepting stops, the operational `GET`s answer 503 `{"status":"stopping"}`, the
REST projection answers 503 `{"error":"The server is stopping; retry shortly."}`,
in-flight calls finish, then the process exits 0. Signals are handled on the HTTP
path only — under stdio, EOF on stdin is the shutdown signal.

`seekwright` has **no `--help` and no `--version` flag**. An unknown flag is a
usage error: `seekwright: unknown flag --help`, exit 2. Usage prose lives in
`README.md`; the binary's contract is the flag list the surface golden
prints.

## `fetch.extractor` is `stdlib`, and that is the whole difference in extraction

`config.known_extractors` is `["stdlib"]`. `trafilatura` is a Python-only
registry member — its library does not ride here, so naming it is refused when
the config is read rather than failing at the first fetch. Consequences an
operator can feel:

- **The answer shape is the same; the cleanliness is not.** Over the 32-case
  corpus, `ocaml-stdlib` and `python-stdlib` give the identical shape — 24 texts
  and 7 named refusals — and hold comparable substance: 84/89 essential phrases
  against the Python reader's 79/89. What the port's reader leaks is the
  furniture: 34/35 boiler rows against 18/35, and trafilatura's 2/35. Against
  trafilatura the port is also ~120× faster on that machine (43.3 ms median
  against 5374.6 ms) and far kinder to unicode (32 cases clean against 20). The
  per-case bar the gate enforces is `test/corpus_html/cases.json`; the
  measurement it was derived from is `test/corpus_html/metrics.md`, the table the
  extract benchmark's Python half once printed.
- **PDFs are refused — by the backend, not by the port.** `pdf-minimal` and
  `pdf-two-pages` come back as a named refusal from `ocaml-stdlib` *and* from
  `python-stdlib`; only trafilatura returns text. The Python deployment's default
  is trafilatura, so PDF works there by default; a Python operator who had set
  `fetch.extractor = "stdlib"` already had this refusal. On this port the
  sentence is
  `cannot extract text from application/pdf; this tool reads HTML, plain text, JSON, CSV`
  (the `type_refusal` path in `lib/fetch/fetcher.ml`), and a truncated PDF is
  refused for its own reason: the xref table is at the end of the file, so a
  partial download is not a document. This is a measured exclusion, recorded in
  this page, not an oversight to work around with a key.
- **JSON and CSV read the same way as Python.** `jsondoc` and `tabledoc` are
  stdlib-only ports of the same line grammar, so `fetch(path=…)` and
  `fetch(structure=true)` behave identically; the differential goldens cover them
  (`jsondoc`, `tabledoc` areas).

## Two config keys are read and refused

`[logging] library_level` and `[logging] access_log` are uvicorn's knobs, and
there is no uvicorn here. Both keys exist (the config grammar is shared), both
are parsed, and setting either to a non-default value is a load-time refusal
naming the reason. Everything else in `[logging]` works.

## Scalars are typed, not coerced

The Python deployment read a dozen scalars loosely: pydantic took `"1_000"`,
`"1.000"`, `"nan"`, `"inf"`, `"yes"`, `"on"` out of a string, and a bare `0` or `1`
as a boolean. This loader takes TOML's types at their word, with one widening —
an integer for a float, or a float with no fractional part for an integer, because
TOML spells one number two ways. So a config that started there can fail to start
here, and it fails by naming the key: `policy.max_snippet_chars: expected an
integer, found '400'`. The rule is stated for operators in
`ocaml-docs/configuration.md`; `test/differential/corpus/config/` keeps the loose
spellings as cases, the goldens pin this port's refusal, and
`test/differential/divergences.tsv` carries the reason for each.

TOML's own float literals survive the cut: `inf`, `+inf` and `-inf` are read (the
loader rewrites them to an overflowing decimal float, which the parser reads and
which lands on the same value). A bare `nan` is refused — `tomllib` plus pydantic
handed a NaN to the same key, and no bound in this file can be satisfied by one.
On the provider payload side, `Provider.Json.number` also refuses non-finite
floats (`inf`, `-inf`, `nan`), which Python's `isinstance(value, (int, float))`
guard accepts. No corpus case feeds this reader a non-finite number, so the
strictness has no golden and no row in `divergences.tsv`: it is pinned by
`test_provider.ml`'s direct-reader cases rather than by a snapshot.

## Live verification is thinner than the shipped surface

All eighteen names are registered and buildable (`lib/factory/registry.ml`).
Live verification in this build has passed for `freeserp`, `anysearch`,
`exa:free` and `parallel:free` — the whole keyless default set — and for the
`fetch:local` read and the `fetch:metadata` refusal. Every other name sits on
`--check`'s `untested` line until a keyed gated run passes, and the four keyed
fetch fallbacks (`fetch:scrappa`, `fetch:tavily`, `fetch:linkup`, and
`fetch:jina`, which is keyless but has not been selected) are constructed and
exercised hermetically without having reached their real endpoints. The runs and
their dates are the live-run table in [`live-tests.md`](live-tests.md).

## Egress and trust store

- **No outbound proxy.** The binary reads no `HTTPS_PROXY`, `HTTP_PROXY` or
  `NO_PROXY`: it resolves the endpoint, vets every answer, and dials the address
  it vetted. An egress policy that needs a proxy belongs at the network layer, in
  front of the role — see [`egress.md`](egress.md) for the endpoint list to
  allow, and `deploy/compose/squid/` for the reference ACLs.
- **Trust anchors come from the OS store.** `Policy_net` builds its TLS config
  once per grant from `Ca_certs.authenticator ()`, which reads the OS store, or
  `SSL_CERT_FILE` when set. A missing store is a startup failure, not a handshake
  failure, and there is no accept-any path.
- **The RNG is installed at startup.** `bin/main.ml` calls
  `Mirage_crypto_rng_unix.use_default ()` after flag parsing and before grant
  construction, because a missing generator would otherwise surface at TLS
  handshake time.

## What a caller cannot tell apart

The wire contract is deliberately unchanged: a tool failure is a 200 with
`isError`, the REST projection's refusals are the same sentences, unset fields
never serialise as `null`, `sanitize_text` still breaks model special-token
literals with a U+200B, and the routing decisions live in `lib/router.ml`, which
imports nothing from `seekwright` — a dependency pin (`test/router_dependencies.expected`)
keeps that true. Cross-tree behaviour is checked by the differential harness:
ten areas of pinned goldens generated from the Python implementation's own
modules, and every registered difference between the two answers is listed, with
its reason, as a row in `test/differential/divergences.tsv`, which
`test_differential_matrix` holds to the `explicit-divergence` goldens in both
directions. The two systematic registered shapes are exactly the two decisions
above: the extractor default, and pydantic's structured validation report where
the port states one sentence.
