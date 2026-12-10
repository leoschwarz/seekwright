#!/usr/bin/env python3
"""Freeze the answer-quality cases from the search-format study's corpus.

The prior study's corpus already carries verbatim results, author-frozen
keypoints and support indices; its committed `gold-matches.json` carries the
digit-free `match` spans `score.py` scores those keypoints on. Copying the
rendered blocks here makes this study's cases independent -- it must not
silently track `study/search-format/` -- while keeping the metric definitions
comparable. The corpus itself is gitignored (regenerable), so this generator
needs a local prior-study checkout; the frozen output here is the evidence.

Usage:
  python3 study/prompt-trimming/make_answer_cases.py
"""

import json
import pathlib
import sys

BASE = pathlib.Path(__file__).resolve().parent
PRIOR = BASE.parent / "search-format" / "corpus.jsonl"
PRIOR_MATCHES = BASE.parent / "search-format" / "gold-matches.json"
OUT = BASE / "cases" / "answer-quality.jsonl"
IDS = [
    "ord-01", "ord-03", "ord-05", "cfl-01", "cfl-02", "cfl-04",
    "dis-01", "dis-03", "dis-04", "stl-01", "stl-03", "noa-01", "liv-04",
]


def present(mapping, key):
    return key in mapping and mapping[key] is not None


def render(response):
    parts = []
    for key in ["query", "provider", "retrieved_at", "answer", "notice"]:
        if present(response, key):
            parts.append(f"{key}: {response[key]}")
    blocks = []
    for index, result in enumerate(response.get("results") or [], 1):
        lines = [f"[{index}] {result.get('title', '')}", result.get("url", "")]
        date = present(result, "published_date")
        score = present(result, "score")
        if date and score:
            lines.append(f"({result['published_date']} · {result['score']})")
        elif date:
            lines.append(f"({result['published_date']})")
        elif score:
            lines.append(f"(score: {result['score']})")
        if present(result, "snippet"):
            lines.append(result["snippet"])
        elif present(result, "text"):
            lines.append(result["text"])
        if result.get("text_truncated") is True:
            lines.append("(truncated: full text at URL)")
        blocks.append("\n".join(lines))
    if blocks:
        parts.append("\n\n".join(blocks))
    return "\n".join(parts)


def main() -> int:
    if not PRIOR.is_file():
        print(f"missing {PRIOR}", file=sys.stderr)
        return 1
    if not PRIOR_MATCHES.is_file():
        print(f"missing {PRIOR_MATCHES}", file=sys.stderr)
        return 1
    matches = json.loads(PRIOR_MATCHES.read_text(encoding="utf-8"))
    cases = {}
    for line in PRIOR.read_text(encoding="utf-8").splitlines():
        if line.strip():
            record = json.loads(line)
            cases[record["id"]] = record
    records = []
    for cid in IDS:
        record = cases.get(cid)
        if record is None:
            print(f"missing prior case {cid}", file=sys.stderr)
            return 1
        rows = matches.get(cid)
        if rows is None or len(rows) != len(record["gold"]["keypoints"]):
            print(f"missing gold-matches entry for {cid}", file=sys.stderr)
            return 1
        keypoints = [
            {
                "text": keypoint["text"],
                "support": keypoint["support"],
                "match": spans,
            }
            for keypoint, spans in zip(record["gold"]["keypoints"], rows)
        ]
        records.append(
            {
                "id": cid,
                "class": "answer",
                "force_answer": True,
                "user": record["question"],
                "script": [{"tool": "search", "result": render(record["response"])}],
                "gold": {
                    "kind": "answer",
                    "first_tool": "search",
                    "keypoints": keypoints,
                    "abstain": record["gold"]["abstain"],
                },
            }
        )
    OUT.write_text(
        "\n".join(json.dumps(record, ensure_ascii=False) for record in records) + "\n",
        encoding="utf-8",
    )
    print(f"wrote {OUT.relative_to(BASE.parent)} ({len(records)} cases)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
