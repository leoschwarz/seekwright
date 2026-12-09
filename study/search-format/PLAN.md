# Search output format study — plan

Status: FINAL v1.1 (2026-12-09), reviewed then executed. Results and the
amendments made during execution are in `REPORT.md` and the section at the
end; the gates were paid before any model output was scored.

## Question

Does a compact rendering of `search` results reduce tokens without losing —
or while improving — retrieval and citation quality for a small model
(`andromeda-llm`), compared with today's output?

## Current format (verified code facts)

- `search_tool`/`output_of` in `lib/server.ml`: the MCP text block is
  `Yojson.Safe.pretty_to_string` of the response JSON; the same JSON also
  rides as `structuredContent` against the advertised `output_schema`.
  The model reads the pretty JSON.
- Wire shape (`Model.result` / `Model.search_response` in `lib/model.ml`):
  per result `title`, `url`, and exactly one of `snippet` (≤500 chars
  default) or `text` (≤2000 chars default) — caps in
  `default_policy_config`, `lib/config.ml` — plus optional
  `text_truncated`, `published_date`, `score`. Wrapper: `query`,
  `provider`, `results`, optional `answer`, `retrieved_at`, `notice`.
  Unset fields are omitted, never `null`.
- `max_results` defaults to 5, max 20 (`lib/server.ml` `search_properties`).
- In-tree precedent: the `answer` tool hands its model numbered blocks
  `[n] title\nurl\nbody` via `Agent.assemble` (`lib/agent.ml`), cites
  `[n]`, and validates cited indices in `Agent.cite`.
- Changing the text block does not break `structuredContent` consumers.

## Hypotheses

1. Pretty-JSON overhead (repeated keys, braces, indentation, `retrieved_at`,
   `provider` echo) is a material share of a 5-result payload.
2. A compact rendering cuts payload tokens materially and does not degrade
   citation validity/precision — or improves them (cite `[2]`, not a long
   URL verbatim).
3. Whether metadata (`published_date`, `score`) earns its tokens is a
   separate ablation, deferred out of v1 (arm C cut, see Review record).

## Arms (identical content per case; semantic field parity across arms)

Common instructions for **every** arm: results are numbered by position
starting at 1; cite as `[n]`. No arm-specific citation line. Arm D's key
legend is part of the common instructions. All arms preserve `answer`,
`notice`, `retrieved_at`, dates, scores and truncation state — arms differ
in rendering only, so the comparison is serializer-only.

| Arm | Rendering | Isolates |
|---|---|---|
| A0 | Current pretty JSON, byte-identical | baseline |
| A1 | Compact JSON, same keys/fields/order | whitespace cost only |
| B′ | Numbered text (Agent.assemble precedent): wrapper lines for query/provider/retrieved/answer/notice, then `[n] title`, URL, inline `(date · score)` when present, `…truncated` marker when set, body | format + citation handle, full parity |
| D | Indexed JSON Lines (below) | machine-parseable compact form |

### Arm D specification (short keys, one record per line)

UTF-8, LF-separated records, no final LF, no insignificant whitespace.
First record (keys in order, when present): `q` query, `p` provider,
`a` answer, `r` retrieved-at, `n` notice. Then one record per result:
`i` 1-based index (mandatory), `t` title, `u` URL (mandatory), `b` snippet,
`x` text, `c` text-truncated, `d` published date, `s` score. Optional
fields omitted, never `null`. Corpus enforces snippet XOR text per result
(in-tree invariant) even though the record shape permits both keys.
`structuredContent` remains the current full JSON for every arm.

Example (3 results):

```jsonl
{"q":"North Sea cod quota for 2027","p":"synthetic","r":"2026-12-09T10:00:00Z","n":"Example corpus"}
{"i":1,"t":"Council sets 2027 cod quota","u":"https://example.org/cod-2027","b":"The Council agreed a 2027 North Sea cod quota of 18,400 tonnes.","d":"2026-12-08","s":0.93}
{"i":2,"t":"Fisheries agreement: full text","u":"https://example.org/agreement","x":"Annex II lists North Sea cod at 18,400 tonnes for 2027; enforcement details continue in Section 9.","c":true}
```

Rationale vs B′: explicit `i` and JSON escaping stop snippet text from
spoofing `[n]` citation handles or record boundaries; truncation signal is
preserved. Risk: cryptic keys may hurt a small model — that is an empirical
question the arm exists to answer.

## Corpus: hybrid (reviewer-adjudicated, user-leaning confirmed)

**24 synthetic cases (primary) + 4 live-frozen cases (sanity only,**
reported separately, never in the primary adoption estimate). Five results
per case.

| Synthetic type | Count | Construction |
|---|---:|---|
| Ordinary answerable | 6 | 3 single-source; 3 needing synthesis across ≥2 results |
| Conflicting values/dates | 4 | Gold says report-the-conflict or pick authoritative/current, per case |
| Stale-vs-current | 4 | Stale result ranked above current; date needed for correct pick |
| Near-duplicate distractors | 4 | Superficially relevant, overlapping vocabulary, distinct support |
| No-answer | 4 | Five plausible non-supporting results; abstention is correct |
| Insufficient-snippet/fetch | 2 | One clearly best fetch target; snippets can't complete the answer |

Construction rules: every answerable case has ≥2 non-supporting results;
every conflict/stale/distractor/fetch case has ≥2 hard distractors;
provider-style `answer` present on 4 cases, `notice` on 4, so wrapper
rendering is exercised. Live set: 2 ordinary, 1 freshness/conflict,
1 insufficient-evidence — searched once via a free provider
(`exa:free`/`searxng`/`freeserp`, whichever runs), then frozen.

This corpus cannot prove: world truth, provider-wide realism,
`text`-backend economics, other-model generalisation, production citation
rates. Synthetic cleanliness can overestimate quality; 4 live cases only
catch obvious failure modes.

## Gold and scoring (frozen before any model output, scored arm-blind)

Per case, written before runs: atomic keypoints; acceptable supporting
result IDs **per keypoint**; abstention label; T2 fetch target. Live cases
second-annotated; 6 synthetic cases audited by a second pass before runs.

## Tasks

- **T1 (primary):** answer from the results, citing every claim as `[n]`.
  28 cases × 4 arms × 1 run = **112 calls**. Plus a stability second run on
  8 predeclared stratified synthetic cases × 4 arms = **32 calls**
  (reps averaged within case; never counted as independent evidence).
- **T2 (fetch pick):** on 6 targeted cases × 4 arms = **24 calls**, answer
  constrained to `FETCH: [n]` or `FETCH: none`; the "why" is not scored.
- **Total: 168 calls.** Temperature 0; model identifier/snapshot, decoding
  settings, output cap, prompts and raw responses all frozen and recorded.

## Metrics (unit of inference = case, clustered)

- **Primary cost:** aggregate paired payload-token saving vs A0,
  `S = 1 − ΣT_arm / ΣT_A0`, over the exact rendered bytes with ONE declared
  tokenizer method (API `prompt_tokens` reported descriptively only).
  Median per-case saving is secondary. Phase 0 verifies whether the
  deployed client sends only the text block or also duplicates
  `structuredContent` — token accounting must match what the model saw.
- **Keypoint recall:** macro per case (mean of per-case recall rates).
- **Citation validity:** resolvable markers ÷ all markers.
- **Hallucinated-citation rate:** responses with ≥1 unresolvable marker ÷
  responses.
- **Claim-level citation precision:** a claim bearing a keypoint counts as
  correctly cited only if its marker is in that keypoint's acceptable-ID
  set (source-set membership alone is not enough).
- **Abstention:** correct on the 4 no-answer cases.
- Output tokens / latency: descriptive only.

## Adoption gates (pre-registered; all vs A0, synthetic primary set)

A candidate qualifies only if:

1. Aggregate token saving ≥20% **and** one-sided 95% query-clustered
   bootstrap lower bound > 0%.
2. Keypoint-recall difference: one-sided 95% lower bound > −5 points.
3. Claim-level citation-precision difference: same > −5-point bound.
4. Citation validity ≥ A0 observed; hallucinated-citation rate no higher.
5. Abstention ≥ A0 and correct on all 4 no-answer cases.
6. If A1 qualifies, prefer it unless B′/D beats it on claim-level citation
   completeness by ≥5 points with no other gate violated.

Any crossed quality bound = **inconclusive**: do not claim non-inferiority
or adopt from point estimates. Even at 168 calls this is a local,
single-model-snapshot decision study, not a powered equivalence result.

## Deliverables and follow-on

- Study only: `study/search-format/` — renderers, corpus, gold, raw
  outputs, scorer, `summary.md` with repro commands and call-cost
  accounting. No `lib/` changes.
- If an arm wins, adoption is a separate change: text-block rendering in
  `lib/server.ml` `output_of` (structured JSON unchanged), tests, and any
  frozen-surface move in `ocaml-tools/surface.expected` per `AGENTS.md`.

## Risks / limitations

- Synthetic author bias (same author: query, snippets, keypoints) — mitigated
  by the trap construction above, second-pass audit, and the live sanity set.
- Temperature 0 ≠ bit-for-bit determinism; no generalisation beyond the
  tested model snapshot and prompt.
- Offline tokenizer may not be the model's tokenizer — declared proxy,
  API usage cross-checked descriptively.
- Snippet path only in v1; `text`-backend (≤2000 chars/result) economics
  deferred to phase 2, as is the date/score ablation (former arm C).

## Amendments made while executing (before scoring model output)

- Gold spans: `gold-matches.json` freezes literal match strings per keypoint,
  each mechanically verified to occur in its supporting result. Recall is
  number-first — digits in the keypoint must appear in the answer, spans decide
  the facts without digits — so paraphrase is not punished and a quoted table
  cannot inflate it.
- Bodies: 4 results carry `text` (the two fetch targets, two stale
  authorities), so the "snippet path only" limit above is partly wrong; the
  `text` economics are still unmeasured.
- Live source: the keyless Wikipedia search API (no provider key on this
  host), frozen at run time with `provider: "wikipedia"`.
- Stability: one extra run over the 8 predeclared cases = 32 calls; total 168.
- Coverage: exactly 4 cases carry a provider `answer` and 4 a `notice` (one
  extra notice was removed).
- A0 is emitted by `study/gen/emit_a0.ml` through the library's own decode,
  encode and `Yojson.Safe.pretty_to_string`, byte-identical to
  `Server.output_of`; the harness never synthesises it.
- Model: the harness posts to the `andromeda-llm` LiteLLM routing alias, which
  serves Qwen4-35B-A3B.
- Bundling: adoption landed in the same change as the study — the `lib/server.ml`
  text block, its description and its pinned tests — because issue #36's
  acceptance criteria require it; the deliverables line above describes the
  study-only phase.
- Arm D keeps `text_truncated: false` while B′ and the shipped renderer omit the
  field, so the arms differ in field survival as well as rendering; the token
  comparison remains serializer-only by design.
- Corpus edit: the committed `stl-01`/`stl-02` provider `answer` fields differ
  from the run-time corpus by one field each. `REPORT.md` recomputes the payload
  table from the committed corpus and records the 15-token/arm delta; no gate
  verdict changes.
- Score text: the shipped renderer wrote a score with the JSON encoder's
  spelling (`0.8100000000000001`), while the B′ renderer the bytes were counted
  on wrote the shortest text that reads back as the same double (`0.81`); nine
  of the 28 cases therefore differed between the two renderers. The shipped
  renderer now writes the shortest text, so the measured bytes are the shipped
  bytes.

## Review record

- 2026-12-09 — adversarial review by Kimi 3.1 Pro
  (`litellm/synthetic/kimi-k3.1-pro`, via Paseo/OMP advisor; bounded to a
  single review pass after steering, recovered from the agent session
  transcript). Verdict: "sound as a screening study; not decision-grade as
  drafted." Skill reference: `kimi-adversarial-review` v1.2 (agent-loop
  plugin, skills MCP server). The copy fetched for that pass is not committed.
- **Real — adopted:** identical `[n]` instructions across arms; semantic
  field parity (B′; arm C cut to a deferred ablation); gold frozen/blind
  with per-keypoint acceptable IDs; claim-level precision; aggregate token
  saving as primary; validity/hallucination definitions; case-clustered
  inference with inconclusive-on-crossed-bound rule; hybrid corpus
  24 synthetic + 4 live (counts/types/distractor rules above); T2 reduced
  to scored `FETCH:` form on 6 cases; arm D (Indexed JSON Lines) added as
  proposed by the reviewer; A1-preference gate.
- **Wrong/partial — rejected or narrowed:** D's record shape permits both
  `b` and `x`; the corpus enforces the in-tree snippet-XOR-text invariant.
  "T2 is subjective" — narrowed rather than dropped: unscored rationale,
  scored machine-readable pick only.
- **Unverified — turned into Phase-0 checks:** whether the deployed client
  transcript duplicates `structuredContent` on top of the text block;
  whether the offline tokenizer tracks the model's; whether `andromeda-llm`
  is approved/servable on this host's LiteLLM key (a sibling Kimi model
  group returned 403 earlier on 2026-12-09).
