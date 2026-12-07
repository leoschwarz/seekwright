# Architecture

One dune workspace holds two packages: `mcp-caps` (the capability layer) and
`seekwright` (the server). Library direction is fixed: `mcp-caps` →
`seekwright` → `seekwright.providers`, `seekwright.fetch`, `seekwright.factory`,
`seekwright.cli`, with `seekwright.text` and `seekwright.wire` as the
stdlib-only floor both big libraries link, and `seekwright.time` under
`seekwright`, its adapters and the CLI. A factory that builds adapters
cannot live in
`lib/`; it would close the cycle. `mcp-caps` never depends back on `seekwright`,
which is what keeps dropping the layer a `seekwright`-side change.

The table is the map an agent needs before changing code. Each row names the
owner of the behaviour, not a complete inventory of its files.

|Path|Role|
|---|---|
|`lib/caps/`|package `mcp-caps`, wrapped as `Mcp_caps`: `authority` (the `'caps` GADT, `Fs`/`Net` operations, `of_confinement`), `policy` / `policy_fs` / `policy_net` (the confinement decisions, never the grants), `tool`, `registry` (`add ~grant` — the one place a grant meets a tool), `controls_raw` (no `.mli`), `event`, `error`, `server` (the only module that knows mcp-kit: `Mcp_caps.Server.of_registry` folds a `Registry.t` into an `Mcp_kit.Server.t`). `lib/caps/dune` keeps `policy_fs` and `controls_raw` in `private_modules`, so the raw-bounds record has no name outside the library|
|`lib/router.ml`|the routing decisions, stdlib-only by machine check: which name serves, the free walk, the fallback rungs, the refusal sentences|
|`lib/model.ml`, `lib/wire/`|the wire records and their `Yojson` encoders (the absent-field rule); `wire/page.ml` is the page and image record both halves of the fetch path speak|
|`lib/text/`|package `seekwright.text`: `Utf8` — every length cap and offset in the tree counts codepoints, not bytes — and `Repr`, the quoting that keeps scraped text from fabricating a log record|
|`lib/time/`|package `seekwright.time`: civil-date arithmetic, the third stdlib-only library|
|`lib/auth.ml`|the optional HTTP bearer token: constant-time comparison, header parsing, and the enabled/disabled decision|
|`lib/sanitize.ml`|the U+200B escape pass on text that leaves the proxy: reversible, idempotent, byte-faithful|
|`lib/config.ml`|TOML config and every key of the frozen surface; credentials from `SEEKWRIGHT_*` env only; an enabled name without its key is startup-fatal; the vocabulary lists (`known_providers`, `free_providers`, `keyless_providers`, `known_fetch_fallbacks`, `known_extractors`)|
|`lib/provider.ml`, `lib/providers/`|`lib/provider.ml` lives in `seekwright` and owns the adapter contract (`module type S`, `Provider.Net` as the HTTP seam, the constraint report, the caps); `lib/providers/` is package `seekwright.providers` (linking `seekwright`) with sixteen adapters over eighteen names, and `mcp_client.ml` is the narrow streamable-HTTP MCP client `exa:free` and `parallel:free` use|
|`lib/engine.ml`, `lib/health.ml`, `lib/usage.ml`|execution around the routing decisions, the circuit-breaker board (the first attempt of any search is never gated, and the board gates fallbacks only), the in-memory aggregate and the append-only JSONL journal|
|`lib/fetch/`|package `seekwright.fetch`: `fetcher` behind the SSRF-validated `Net` grant, `remote_target`, `extractor` (the backend contract and the shared plumbing) + `extract_stdlib` (the one backend this build can construct), `extract_pool` (bounded worker domains), `fallback` + the five `fallback_*` readers, `jsondoc`, `tabledoc`, `page_cache`, `capture` (the opt-in corpus of what the local reader read)|
|`lib/factory/`|package `seekwright.factory`: the `Factory` façade (`build_providers`, `build_fetch_stack`, `build_app`, `grant_of_endpoint`) whose signature is `include module type of` over `providers_build`, `verdict`, `fetch_stack`, `app` — those four own their own types and contracts, and the façade re-types nothing; `grants` is the one sealed module and `grants.ml` the single funnel every served grant goes through; `Registry.rows` is one declarative row per name — endpoint, credential, cost model, live status|
|`lib/agent.ml`|agent mode: the fixed retrieval plan and **exactly one** model call; the model writes prose, never drives retrieval|
|`lib/server.ml`|the audit surface (`Server.registry`: one `Registry.add` per tool with its grant named), the three tools, both transports, `/healthz`, the dashboard, the REST projection, the Host allowlist (re-applied per request on a keep-alive `/mcp` connection, since `mcp-kit` owns `Origin` only), and the drain|
|`lib/cli/`|package `seekwright.cli` (`Cli_flags`, `Cli_check`, `Cli_client`, `Cli_extract`, `Cli_metrics`, `Cli_serve`): the decisions and reports, each taking its input and its network as arguments — no module here writes a stream or calls `exit`|
|`lib/log.ml`, `lib/prompts.ml`, `lib/dashboard_html.ml`, `lib/http_head.ml`, `lib/version.ml`|dotted event names on stderr; the embedded model-facing prose; the one self-contained dashboard page; the request/response byte ceilings; the generated version module|
|`bin/main.ml`|flag parsing, the CLI dial grant opened for `--server`, the `Factory.build_app` call, `Server.mcp_server`, transport dispatch, and exit status; its `dune` also carries the stdio smoke and the `--check` report pins|
|`test/`|the suites, one per module it exercises; `support/` (`Test_support`, `Binary_harness` — the one copy of each helper), `differential/` (corpus, goldens, `divergences.tsv`, properties, matrix), `should_not_compile/`, `log_guard/`, `conformance/`, `corpus_html/`, `fetch_support/`|
|`live/`|`seekwright-live`: the explicit live runner, its case inventory (`Cases`), its per-case assertions (`Checks`) and its own hermetic suite|
|`ocaml-tools/`|tree-reading instruments: `surface.ml` (the frozen manifest), `resources.ml` (the prose and dashboard pins), `egress_lists.ml` (the deployment's host lists), `extract_bench/` (the extraction corpus bench and its digests)|
|`ocaml-docs/`|the operator's pages; every page describes this tree only|
|`deploy/compose/`|the two-role unit set: `compose.yaml`, one config per role, the egress inputs under `egress/`, the rendered lists under `generated/`, reference Squid ACLs under `squid/`|
|`examples/`|four runnable servers, the layer's own audit surface: `echo.ml` (mcp-kit with no capability code, the plan's fallback path), `caps_echo.ml` (the same tool registered through `mcp-caps`, no power), `read_source.ml` (a filesystem grant), `gated_search.ml` (a network grant)|
|`skills/`|the operator-facing agent skills (`seekwright`, `seekwright-deploy`); the engineering skills are under `.agents/skills/`|

The capability boundary is the audit surface. A grant has no constructor outside
`mcp-caps`'s policy functions, so a test cannot hand-wire an I/O-capable app; it
builds the app through the factory and injects at the seam instead. `lib/caps/README.md`
owns that contract, and `test/should_not_compile/` pins the refusals.
