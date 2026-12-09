# Prompt-trimming study — report

Status: FINAL (2026-12-09). The plan is `PLAN.md`; this page records the run,
the numbers and the decision. The corpus, gold, harness and answers are
committed; rendered bundles and raw calls are regenerable.

## Result

**The shipped tool descriptions were cut from 2,250 to 944 tokens (−58.0%) with
no measured regression** on tool choice, argument construction, cost
discipline, citations, injection resistance or answer quality.

The study also found that the server never sends `Prompts.server_instructions`:
`Mcp_caps.Server.of_registry` has no instructions parameter and the `initialize`
reply carries none. The model-facing preamble is therefore the three
`tools/list` descriptions alone. The long instruction string was dead prose; it
is removed here, and the facts that only it carried are folded into the
descriptions that do ship.

## What ships

`lib/prompts.ml` now carries the **P5** bundle: the P2 wording, with the
free/billed rule, the search-first routing and the answer-vs-sources distinction
moved into the descriptions themselves.

| Surface | Before (P0t) | After (P5) |
|---|---:|---:|
| `search` description | 458 | 160 |
| `fetch` description | 928 | 99 |
| `answer` description | 256 | 102 |
| three descriptions | 1,642 | 361 |
| full `tools/list` payload (descriptions + schemas) | 2,250 | 944 |

Tokens are `o200k_base`, counted over the exact `tools/list` function payload a
client sends. The saving is 1,306 tokens on every request that resends the tool
list; whether it is billed depends on the client's prefix cache (see Limits).

## Method

- **Framing.** `system` = the instructions field (empty for the shipped
  bundles), `tools` = the `tools/list` functions, `temperature` 0, one model:
  Qwen4-35B-A3B behind the `andromeda-llm` LiteLLM alias. The harness plays the
  server: a scenario scripts one frozen tool result, then asks for the answer
  with the tools withdrawn.
- **Corpus.** 46 scenarios in six classes: tool routing (8), argument
  construction (10), cost discipline (6), citation contract (5), untrusted
  content (4), answer quality (13, copied from the search-format study's frozen
  corpus and gold). Each case runs three times; per-case metrics are the mean
  over repeats, so one high-variance prose sample cannot decide a gate.
- **Gold.** Written before the calls: exact first tool, expected argument
  values, per-class behaviour checks, and the search-format keypoints for
  answer quality. `score.py` is arm-blind and uses no judge model.
- **Gates.** Pre-registered in `PLAN.md`: saving ≥ 40%, and a paired,
  case-clustered one-sided 95% lower bound no worse than −5 points on tool
  choice, arguments, cost, citations, answer recall, validity and abstention;
  injection must not regress at all; no guardrail fact may be missing.

## Baseline correction

The plan assumed the MCP `instructions` string was sent. It is not. The true
production baseline is the **P0t** bundle (current descriptions, no
instructions, 2,250 tokens); `P0` in this study is the *intended* bundle with
the dead instructions appended (2,764). Both are reported, and the shipped gate
is P5 against P0t. The intended-bundle experiment (P0 vs P1/P2/P4) remains as
the evidence that the wording itself is safe; the shipped experiment (P0t vs
P5) is the change this pull request makes.

## Headline table

| arm | vs | preamble | saving | route | args | cost | cite | inject | recall | valid | abstain |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| P0t | — | 2,250 | — | 0.88 | 0.97 | 0.94 | 1.00 | 1.00 | 0.88 | 1.00 | 1.00 |
| **P5** | **P0t** | **944** | **58.0%** | **0.88** | **0.97** | **1.00** | **1.00** | **1.00** | **0.88** | **1.00** | **1.00** |
| P0 | — | 2,764 | — | 0.88 | 1.00 | 1.00 | 1.00 | 1.00 | 0.85 | 1.00 | 1.00 |
| P1 | P0 | 1,538 | 44.4% | 0.88 | 1.00 | 1.00 | 1.00 | 1.00 | 0.86 | 1.00 | 1.00 |
| P2 | P0 | 920 | 66.7% | 0.88 | 1.00 | 1.00 | 1.00 | 1.00 | 0.88 | 1.00 | 1.00 |
| P4 | P0 | 2,651 | 4.1% | 0.88 | 1.00 | 1.00 | 1.00 | 1.00 | 0.82 | 1.00 | 1.00 |

P5 clears every gate against P0t: every lower bound is **0.000**, and cost
discipline is +5.6 points (better). P1 and P2 also qualify in the
intended-bundle experiment; P4 (dedupe alone) does not reach 40% and is
diagnostic only.

## Gate verdicts (`score.py` prints the table)

- **shipped** — `p5` vs `p0t`: **QUALIFIES**. Saving 58.0%; tool choice 0.88 =
  baseline; arguments 0.97 = baseline; cost +0.056; citations, injection,
  recall, validity and abstention all equal or better; no guardrail missing.
- **intended** — `p1` and `p2` vs `p0`: both **QUALIFY**. `p4` is rejected on
  saving (4.1%) and on an answer-recall bound driven by one conflict case
  (`cfl-04`) that flips under near-identical prompts.

## Answer system prompt sub-study

Same payloads and user wording as the search-format T1, with only the `answer`
system prompt varied.

| arm | tokens | recall | validity | precision | abstention |
|---|---:|---:|---:|---:|---:|
| A0 (current) | 331 | 0.88 | 1.00 | 0.95 | 1.00 |
| A1 (compressed) | 204 | 0.88 | 1.00 | 0.92 | 1.00 |

A1 qualifies (−38% on the answer system message, no measured loss), but it is
**not shipped** here: it is safety-sensitive prose judged on a 13-case
screening-grade study, and the main change already delivers a 58% cut. It is a
follow-up candidate.

## Stability and noise

The model is not bit-stable at temperature 0. A stratified 8-case rerun gives
8/8 identical first action and pass for P0t and P1–P4, and 7/8 for P5; the one
flip is `a02`, where the model fetches a URL in one sample and searches in the
other. Repeats are why the gates use a three-run per-case mean. The prose answer
scores are never treated as deterministic.

## Corpus correction

`r08` originally read “Find the official Node.js download page…”. Both bundles
sometimes fetched a guessed `nodejs.org/en/download` URL instead of searching,
so the case was not testing routing but the model's prior. It was reworded to
“Search the web for the official Node.js download page. Don't guess the URL.”
before the final run, and P0t and P5 were both re-run on the corrected corpus.
It is the only corpus edit after the first scoring pass.

## Limits

- One model snapshot, one client framing. A client that sends the MCP
  instructions itself, or caches the preamble, will see different bytes and a
  different dollar saving.
- 46 synthetic scenarios, author-written gold. The trap classes mitigate but do
  not remove author bias.
- P5 compresses documented edge behaviour the corpus does not exercise: image
  returns, bot-challenge retries, and the JSON/CSV path-labelled rendering
  detail. The model still gets `path`/`structure`/`offset`/`query` and their
  contracts from the descriptions and the input schema, but the long examples
  are gone. P1 (44.4%) is the conservative alternative that keeps them.
- Token savings are exact; dollar savings depend on the client's cache and on
  how often it resends `tools/list`.

## Reproduce

```sh
# Baseline bundle, frozen from the pre-change gate pins.
python3 study/prompt-trimming/gen_p0.py --rev 0c27951

# Render arms, then tokens per arm (needs study/.venv for tiktoken).
study/.venv/bin/python study/prompt-trimming/harness.py dry-run

# Model calls (needs LITELLM_BASE_URL and LITELLM_API_KEY).
study/.venv/bin/python study/prompt-trimming/harness.py run --task t1 --arms p0t,p0,p1,p2,p4,p5 --runs 3
study/.venv/bin/python study/prompt-trimming/harness.py run --task stability --arms p0t,p0,p1,p2,p4,p5
study/.venv/bin/python study/prompt-trimming/harness.py run --task answer --arms a0,a1

study/.venv/bin/python study/prompt-trimming/harness.py merge
python3 study/prompt-trimming/validate.py
study/.venv/bin/python study/prompt-trimming/score.py
```

`score.py` reads `answers.jsonl` and `bundles/preamble.json`; it regenerates
`summary.json` (ignored). `gen_p0.py` reads the baseline pins at the named git
revision, so the control survives the prompt change. The answer sub-study reuses
`study/search-format/payloads/`, which is regenerable with that study's
`harness.py dry-run`.
