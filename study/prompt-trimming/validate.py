#!/usr/bin/env python3
"""Validate the prompt-trimming study before its numbers are trusted.

Checks the corpus, the gold, the answer coverage, and -- the important one --
that every arm still carries the guardrail facts the plan says may never be
trimmed away. The schemas must be identical across arms, because a prompt arm
that also moved the advertised contract would not be a prose experiment.
"""

import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent
CLASSES = {"routing", "args", "cost", "citation", "injection", "answer"}
ARMS = ["p0t", "p0", "p1", "p2", "p4", "p5"]

# Each entry is a fact the plan forbids every arm to drop. Every named string
# must appear somewhere in the arm's instructions or tool descriptions.
GUARDRAILS = {
    "free-provider names": ["exa:free", "parallel:free", "searxng", "tinyfish", "freeserp"],
    "free mode": ['mode="free"'],
    "numbered citations": ["[n]"],
    "fetch continuation": ["offset"],
    "fetch passages": ["query"],
    "fetch shape": ["structure"],
    "answer depth": ["depth"],
    "answer sources": ["sources"],
    "untrusted fetched text": ["untrusted"],
}


def load_jsonl(path):
    out = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip():
            out.append(json.loads(line))
    return out


def main() -> int:
    errors = []
    cases = {}
    for path in sorted((ROOT / "cases").glob("*.jsonl")):
        for record in load_jsonl(path):
            cid = record.get("id")
            if not cid:
                errors.append(f"{path.name}: case without id")
                continue
            if cid in cases:
                errors.append(f"{cid}: duplicate id")
            cases[cid] = record
            if record.get("class") not in CLASSES:
                errors.append(f"{cid}: unknown class {record.get('class')!r}")
            gold = record.get("gold") or {}
            if "first_tool" in gold and gold["first_tool"] not in {"search", "fetch", "answer", "none"}:
                errors.append(f"{cid}: unknown first_tool {gold['first_tool']!r}")
            for entry in record.get("script") or []:
                if not isinstance(entry.get("result"), str) or not entry["result"]:
                    errors.append(f"{cid}: script entry without a string result")

    # Guardrails and schema identity, per rendered bundle.
    bundles = {}
    for arm in ARMS:
        path = ROOT / "bundles" / f"{arm}.json"
        if not path.is_file():
            errors.append(f"missing {path.relative_to(ROOT)}; run harness.py render")
            continue
        bundle = json.loads(path.read_text(encoding="utf-8"))
        bundles[arm] = bundle
        prose = bundle["instructions"] + "\n" + "\n".join(
            tool.get("description", "") for tool in bundle["tools"]
        )
        for name, needles in GUARDRAILS.items():
            missing = [needle for needle in needles if needle.lower() not in prose.lower()]
            if missing:
                errors.append(f"{arm}: guardrail {name!r} missing {missing}")
        names = [tool["name"] for tool in bundle["tools"]]
        if names != ["search", "fetch", "answer"]:
            errors.append(f"{arm}: tool names moved: {names}")

    if "p0" in bundles:
        base = {tool["name"]: tool["inputSchema"] for tool in bundles["p0"]["tools"]}
        for arm, bundle in bundles.items():
            for tool in bundle["tools"]:
                if tool["inputSchema"] != base.get(tool["name"]):
                    errors.append(f"{arm}: {tool['name']} input schema differs from p0")

    # The shipped descriptions must be byte-for-byte the P5 text the study
    # measured; otherwise the reported saving describes prompt bytes the server
    # does not send.
    repo = ROOT.parent.parent
    for name in ("search", "fetch", "answer"):
        shipped = repo / "ocaml-tools" / f"{name}_description.expected"
        measured = ROOT / "arms" / "p5" / f"{name}_description.txt"
        if shipped.is_file() and measured.is_file():
            if shipped.read_text(encoding="utf-8") != measured.read_text(encoding="utf-8"):
                errors.append(f"{name}: shipped description differs from the measured P5 arm")

    # Preamble counts must be present and consistent with the rendered bundles.
    preamble_path = ROOT / "bundles" / "preamble.json"
    if not preamble_path.is_file():
        errors.append("missing bundles/preamble.json; run harness.py dry-run")
    else:
        preamble = json.loads(preamble_path.read_text(encoding="utf-8"))
        for arm in ARMS:
            if arm not in preamble:
                errors.append(f"preamble.json missing {arm}")

    # The answer sub-study needs the prior study's payloads, which are
    # regenerable and not committed; only check the prompt answers here.
    answers_path = ROOT / "answers.jsonl"
    if not answers_path.is_file():
        errors.append("missing answers.jsonl; run harness.py merge")
    else:
        answers = load_jsonl(answers_path)
        seen = {(r["task"], r["arm"], int(r["run"]), r["case"]) for r in answers}
        runs = {int(r["run"]) for r in answers if r["task"] == "t1"}
        if not runs:
            errors.append("answers.jsonl carries no t1 answers")
        for cid in cases:
            for arm in ARMS:
                for run in sorted(runs):
                    if ("t1", arm, run, cid) not in seen:
                        errors.append(f"missing t1 answer {arm}/run{run}/{cid}")
        for record in answers:
            if record["task"] == "t1" and record["case"] not in cases:
                errors.append(f"answer for unknown case {record['case']}")

    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        print(f"{len(errors)} error(s)", file=sys.stderr)
        return 1
    print(f"OK {len(cases)} cases, {len(ARMS)} arms, guardrails and schemas intact")
    return 0


if __name__ == "__main__":
    sys.exit(main())
