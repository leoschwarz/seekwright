# Search output format: measured result

Test-time model: `andromeda-llm` (vLLM, temperature 0, one snapshot). 168 calls
(112 T1 answers, 32 stability repeats, 24 fetch picks) against a frozen corpus
of 24 synthetic plus 4 live-frozen cases, 5 results each. No provider billing:
the corpus is fixed text, so every arm sees byte-identical content and only the
rendering differs.

## Result

| arm | rendering | payload tokens | saving | recall | cite precision | cite completeness | T2 picks |
|---|---|---:|---:|---:|---:|---:|---:|
| A0 | pretty JSON (previous output) | 13,462 | — | 0.926 | 0.630 | 0.685 | 5/6 |
| A1 | compact JSON | 10,822 | 19.6% | 0.907 | 0.741 | 0.815 | 5/6 |
| **B′** | **numbered text** | **9,929** | **26.2%** | **0.944** | **0.759** | **0.870** | **6/6** |
| D | indexed JSON Lines | 11,135 | 17.3% | 0.907 | 0.778 | 0.778 | 5/6 |

These are the 24 synthetic cases, the pre-registered primary set. The four
live-frozen cases are reported separately and never enter the gates; for them
B′ saves 25.2% and its recall is 1.000, like every arm.

Citation validity was 1.000 and hallucinated citations 0.000 for all four arms;
abstention was correct on every abstain case for all four arms. The API's own
`prompt_tokens` agree with the offline counts (18,561 → 14,308, −22.9%; offline
full-prompt counts −22.6%), so the saving is not a tokenizer artifact; the API
absolute totals also carry chat-template overhead.

**Adopted: B′.** It clears the pre-registered gates (`score.py` prints the gate
table): saving 26.2% with a case-clustered one-sided lower bound of 25.1%,
recall and claim-level precision differences not below −5 points, validity and
hallucination no worse, abstention no worse, and 6/6 fetch picks. The precision
difference is +13.0 points but its clustered lower bound is 0.000, so the
honest claim is "precision not worse", not "precision proven better". A1 misses
the 20% saving gate (19.6%); D misses it too (17.3%). Recall differences are
small and noisy — prose answers are not bit-stable at temperature 0 (2/8
identical across repeats, the abstentions), so the same caveat applies: "no
measurable recall loss".

## What changed in the tree

- `lib/server.ml`: `search_text_block` renders `query`, `provider`,
  `retrieved_at`, `answer`, `notice` as lines, then `[n] title`, URL, inline
  `(date · score)` when present, body, and `(truncated: full text at URL)` when
  set. `search_output` keeps `structuredContent` as the wire JSON, so the
  advertised `output_schema` and JSON consumers are untouched. `fetch` and
  `answer` still render pretty JSON.
- Numbering is one-based by position and matches the `answer` prompt's `[n]`
  handles; the same numbering the `answer` tool already used.
- `test/test_p8_server.ml` pins the exact text block and the unchanged
  `structuredContent`; `README.md` states the text block shape.

## Limits

- Synthetic cases are author-constructed; gold keypoints and their match strings
  were frozen before any model output, and every match string is mechanically
  verified to occur in its supporting result, but author bias is still possible.
- One model snapshot, one prompt, snippet-bodied results. The `text` backend
  (up to 2,000 chars per result) and the date/score ablation are not measured.
- Four live-frozen cases only sanity-check realism; they were excluded from the
  decision numbers.
- A client that forwards both `text` and `structuredContent` to the model would
  still pay the JSON bytes; this study measures the text block only.

## Reproduce

```sh
python3 study/search-format/validate.py
python3 study/search-format/harness.py merge
dune build study/gen/emit_a0.exe            # byte-exact A0 from the library
_build/default/study/gen/emit_a0.exe study/search-format/corpus.jsonl study/search-format/payloads/a0
python3 study/search-format/harness.py render
python3 study/search-format/harness.py dry-run
python3 study/search-format/harness.py run --task t1 --arms a0,a1,bp,d --concurrency 6
python3 study/search-format/harness.py run --task stability --arms a0,a1,bp,d --concurrency 6
python3 study/search-format/harness.py run --task t2 --arms a0,a1,bp,d --concurrency 6
python3 study/search-format/score.py
```

`run` needs `LITELLM_BASE_URL` and `LITELLM_API_KEY`; `dry-run` needs tiktoken
(`study/.venv`). The measured answers, with per-call usage, are in
`answers.jsonl`; the full metric table is `summary.json`.
