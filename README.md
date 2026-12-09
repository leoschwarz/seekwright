# seekwright

seekwright is a self-hosted MCP server for web search. An MCP client gets three
tools — `search`, `fetch` and `answer` — and the server routes them across many
providers behind one normalised interface, so the caller never learns a vendor's
request format. Every result and answer source names the provider that served it.

It ships as one native executable. The image is Alpine, runs as UID 10001, and
adds only `/usr/local/bin/seekwright`, the libraries it needs and a CA trust
store — no interpreter, no opam or dune, and no compiler at run time. The
provider and fetch-fallback inventory is in
[`ocaml-docs/egress.md`](ocaml-docs/egress.md), and the frozen manifest is in
`ocaml-tools/surface.expected`.

## Quick start (Docker)

```bash
VERSION="$(dune build version.txt >/dev/null; cat _build/default/version.txt)"
docker build -f Containerfile.ocaml --build-arg SEEKWRIGHT_VERSION="$VERSION" \
  -t seekwright:dev .
docker run --rm -p 127.0.0.1:8000:8000 seekwright:dev --http --host 0.0.0.0
curl -s http://127.0.0.1:8000/healthz
```

With no config file it starts on the keyless providers (`exa:free`,
`parallel:free`, `freeserp`) and needs no account, key or card. `GET /healthz`
answers `{"status":"ok","providers":[...],"uptime_s":...}`.

`--host 0.0.0.0` is needed inside the container: the default bind is loopback,
and a published port cannot reach the container's own loopback. See
[`ocaml-docs/container.md`](ocaml-docs/container.md) for mounts, secrets,
scanning and read-only operation.

## The three tools

| Tool | What it does |
| --- | --- |
| `search` | One query to one provider, normalised results. `mode="free"` keeps the route on providers that cannot bill. The MCP text block numbers the results `[n]` so a model can cite positions; `structuredContent` stays the full JSON. |
| `fetch` | A URL in, extracted text out. Reads HTML, plain text, JSON and CSV; PDFs are a named refusal. `offset`, `query`, `path` and `structure` read a long page different ways. |
| `answer` | A server-built retrieval plan, one model call, and citations validated against pages the server retrieved. Off until `[agent] enabled = true`. |

The tools are MCP over stdio or streamable HTTP at `/mcp`, and also REST at
`POST /api/v1/search`, `/api/v1/fetch` and `/api/v1/answer`.

## Configure

Config file: `$SEEKWRIGHT_CONFIG`, otherwise `~/.config/seekwright/config.toml`.
Keys come only from `SEEKWRIGHT_*_API_KEY` environment variables, named for the
backend (for example `SEEKWRIGHT_EXA_API_KEY` for `exa`). Keyless names such as
`exa:free` never read a key; an enabled keyed provider with no key is a startup
error.

```toml
default_provider = "exa:free"

[providers."exa:free"]
enabled = true

[providers.freeserp]
enabled = true
```

Enabling nothing resolves to the same three keyless names. Set
`SEEKWRIGHT_API_KEY` to require `Authorization: Bearer <token>` on every HTTP
route except `GET /healthz`. The full key list, flag combinations and exit codes
are in [`ocaml-docs/configuration.md`](ocaml-docs/configuration.md).

## Everyday commands

```bash
seekwright                         # stdio MCP (the default transport)
seekwright --http --port 8000      # streamable HTTP at /mcp on 127.0.0.1:8000
seekwright --check                 # validate the config and probe providers that have a probe
seekwright --check --live          # also run one real search per ready provider; billed names cost money
seekwright search "OCaml 5.3 released" --provider exa:free --json
seekwright fetch https://example.com --query "status code"
seekwright answer "what changed in Dune 3.21" --depth brief   # agent mode and a key required
```

The `search`, `fetch` and `answer` verbs call a running deployment at
`http://127.0.0.1:8000`; use `--server` for another address. There is no
`--help` or `--version`: an unknown flag or verb exits 2.

## Run from source

OCaml 5.3.0, dune ≥ 3.11, and the packages the two `.opam` manifests declare.
`libgmp-dev` is required by zarith through `tls`.

```bash
opam install . --deps-only --with-test --with-doc -y
dune build @install
_build/install/default/bin/seekwright --check
```

## What it will not do

- **No accounts or per-caller identity.** One optional shared bearer token can
  guard the listener; there are no users, quotas or tenancy.
- **No search cache or query corpus.** Every search reaches a provider. A fetch
  page cache and an extraction corpus are opt-in and local.
- **No guessed routing.** The caller names a provider or inherits a configured
  default and fallback; the query is never classified to pick one.
- **No silent billable escalation.** Routing never climbs to a provider the
  caller did not allow.
- **No PDF text.** `fetch` reads HTML, plain text, JSON and CSV; PDFs are a
  named refusal.
- **No outbound proxy inside the process.** Egress is the operator's network
  boundary; see [`ocaml-docs/egress.md`](ocaml-docs/egress.md).

## Privacy

By default the process writes nothing to disk. Three opt-in keys write:
`[dashboard] history_path` (append-only usage journal), `[fetch] cache_dir`
(page cache) and `[fetch] capture_dir` (extraction corpus). Query text is sent
only to the provider that answers, and to stderr only when
`[logging] log_queries` is set. Provider keys go only to their own endpoint.
Details are in [`ocaml-docs/privacy.md`](ocaml-docs/privacy.md).

## Where to read more

| Page | Covers |
| --- | --- |
| [`VISION.md`](VISION.md) | Product scope, precedence and non-goals |
| [`ocaml-docs/divergences.md`](ocaml-docs/divergences.md) | What this build does differently, and its known exclusions |
| [`ocaml-docs/configuration.md`](ocaml-docs/configuration.md) | Config sections and keys, environment variables, flags, exit codes |
| [`ocaml-docs/container.md`](ocaml-docs/container.md) | Building and running the image, mounts, user, healthcheck, scanning |
| [`ocaml-docs/egress.md`](ocaml-docs/egress.md) | Outbound endpoints, provider by provider, and the no-proxy stance |
| [`ocaml-docs/privacy.md`](ocaml-docs/privacy.md) | Stored data, backups, wiping, dashboard and metrics routes |
| [`ocaml-docs/deploying.md`](ocaml-docs/deploying.md) | The two-role deployment and its secrets checklist |
| [`ocaml-docs/live-tests.md`](ocaml-docs/live-tests.md) | Running the live harness and what it has covered |
| [`ocaml-docs/testing.md`](ocaml-docs/testing.md) | The hermetic suite, goldens and property tests |

Contributions and the local gate are described in
[`CONTRIBUTING.md`](CONTRIBUTING.md). The project is Apache-2.0 licensed
([`LICENSE`](LICENSE)).
