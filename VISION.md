# Vision

What this project is for, what it will refuse, and which good wins when two collide.
Every task and decision steers by this page; if a task cannot be reconciled with it, the
reconciliation is a change to this page in the same pull request: either the task is
refused, or this page states which goal yields and why. The mechanism is the
module map in [`ocaml-docs/architecture.md`](ocaml-docs/architecture.md), the
open work is the draft pull requests, and every name a caller may depend on is
printed by `ocaml-tools/surface.ml` and pinned in
[`ocaml-tools/surface.expected`](ocaml-tools/surface.expected).

## Possibilities

- **Every provider worth using, behind one shape.** Search, extraction and answering
  reached as three operations whatever vendor answers, so a calling model never learns a
  vendor's request format.
- **A first run with nothing to arrange.** One image build and one `docker run` search
  with no account, key, card or config edit: with no config file the server runs on the
  names that answer anonymously.
- **A router the caller can afford.** With nothing named, a search may pick by a declared
  priority — cost, quality, task — but only where it can state the price and the evidence
  for its pick.
- **Answers that can be checked.** `answer` writes prose over pages the server retrieved
  and publishes only the citations it validated.
- **One person can run it.** A single process, no database, no cache, no account system,
  observable from logs and a dashboard.

## Main goals

- A fresh clone searches and fetches before any configuration exists.
- Every response names the provider or fallback that served it, and the price it declared.
- Adding or removing a vendor is configuration, not code.
- The surface is enumerable and checked: the three tools and every frozen name move only
  in a pull request that moves the code and the printed surface together — the printed
  manifest is a checked-in golden, so drift fails the build rather than the review.
- An `answer` citation resolves to a page this deployment actually retrieved.

## Diagnosis

Vendor APIs differ in shape, price and quality, and they churn. Free tiers are metered, so
"free" is a quota with a delay rather than a property. A model caller cannot be trusted to
know which vendor it is spending, and an operator who runs a proxy privately will not
accept a second service to operate for auth, storage or accounting. What is hard is not
calling an API; it is keeping the price, the provenance and the surface honest while the
vendors behind them change.

## The bet

One honest proxy over many providers beats both a single-vendor integration and a
meta-router that hides which vendor answered. The cost accepted: the caller names a
provider or inherits a declared default, and everything that needs shared state — accounts,
tenancy, a cache — stays out even where it would be convenient.

## Precedence

Highest first. When two collide, the earlier line wins.

1. **A caller's explicit input beats every server policy.** A named provider is dispatched,
   a named cap is honoured, a named fallback is the one tried. Defaults and routing only
   fill in what the caller left unnamed.
2. **What leaves the server stays safe.** SSRF bounds, redaction and sanitisation are not
   configurable off, and no convenience removes them.
3. **Coverage beats surface stability.** A useful provider or extraction endpoint is added
   even though it widens the name set and the config; widening a frozen name is a decision,
   not a reason to refuse.
4. **Honest cost beats convenient spending.** No call bills at a price the caller did not
   choose. An unnamed search uses names that cannot bill; a router that picks by cost,
   quality or task is allowed only once it can state the price it picked.
5. **One-operator operability beats multi-user features.** No accounts, per-caller
   identity or quotas, no tenancy, cache or stored corpus, even when that costs a shared
   deployment. One optional shared bearer token may guard the listener; that is
   authentication without becoming an account system.
6. **Measurement beats judgement for a default — and a caller's explicit value beats both.**
   A default is the server's best reasoned answer, configurable by the operator and
   overridable per call.

## Non-goals

- **No accounts on the listener.** Forbids sign-in, OAuth, per-caller identity and
  per-caller quotas; one deployment serves one operator's keys. One shared bearer token
  (`SEEKWRIGHT_API_KEY`) may guard the listener as an operator-wide access check, and
  `GET /healthz` stays outside it for probes.
- **No cache and no stored corpus.** Forbids a result cache, a replayed index and a
  news/corpus operation; every search reaches a provider. The `fetch` page cache does
  not reverse this: it is opt-in (`fetch.cache_dir`), short-TTL storage of one fetched
  page to save re-reading the same URL, and it never serves a search or outlives its
  TTL.
- **No inferred routing from the query.** Forbids a classifier that reads the question and
  silently spends on a vendor; a task route must be declared by the caller.
- **No silent escalation to a billable rung.** Forbids a walk that hides which vendor
  answered or bills without the caller's setting allowing it.
- **No model-driven retrieval loop inside the server.** Forbids `answer` deciding to run
  another search; its plan is fixed and costs a bounded amount by arithmetic.
- **No scraped results pages as providers.** Forbids a parser over a search engine's HTML;
  a provider needs a documented endpoint and terms.
- **No egress allow-list inside the application.** Forbids a second copy of the
  deployment's network boundary; which hosts are reachable follows from which names are
  enabled, and the network layer enforces the rest.

## Amendment log

- **2026-10-27** — written. Precedence settled by the maintainer: explicit caller input
  first, coverage over surface stability, one-operator operability over multi-user, and a
  priced router as a future possibility rather than a refusal.
- **2026-11-16** — pointers retargeted after the reference implementation left the tree:
  one dune workspace with one implementation, so the mechanism is the module map, the open
  work was the planning directory, the frozen surface is a printed golden, and the first run is a built
  image rather than a package-manager checkout. No goal, precedence line or non-goal
  changed; the artifact did.
- **2026-12-05** — the listener gained one optional shared bearer token
  (`SEEKWRIGHT_API_KEY`). The non-goal still forbids accounts, per-caller identity and
  quotas; a single operator-wide credential is not an account system, and `GET /healthz`
  remains unauthenticated for probes.
