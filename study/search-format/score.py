"""Scores the study from the committed answers; no model judges anything.

Every number here is a function of the recorded bytes: payload tokens from the
rendered text, keypoint recall from literal match strings frozen in the gold,
and citation checks from the marker positions in the answer. The gold carries
`match` strings precisely so recall does not need a judge.
"""

from __future__ import annotations

import argparse
import json
import pathlib
import random
import re
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parent
CASES = ROOT / "cases"
ARMS = ["a0", "a1", "bp", "d"]
MARKER = re.compile(r"\[(\d+)\]")
NUMBER = re.compile(r"\d[\d,]*(?:\.\d+)?")
SENTENCE_SPLIT = re.compile(r"(?<=[.!?])\s+|\n+")
RESULT_COUNT = 5


def number_tokens(text: str) -> set[str]:
    return {re.sub(r",", "", number) for number in NUMBER.findall(text)}


def norm(text: str) -> str:
    text = unicodedata.normalize("NFKC", text)
    return re.sub(r"\s+", " ", text).strip().lower()


def load_cases() -> dict[str, dict]:
    matches = json.loads((ROOT / "gold-matches.json").read_text(encoding="utf-8"))
    out = {}
    for path in sorted(CASES.glob("*.jsonl")):
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.strip():
                record = json.loads(line)
                for keypoint, spans in zip(record["gold"]["keypoints"], matches.get(record["id"], [])):
                    keypoint["match"] = spans
                out[record["id"]] = record
    return out


def load_answers() -> dict[tuple[str, str, int, str], dict]:
    """The committed answers JSONL, keyed by (task, arm, run, case).

    [answers.jsonl] is the frozen evidence; [raw/] is a regenerable dump and is
    not committed, so the scorer must never depend on it.
    """
    out = {}
    path = ROOT / "answers.jsonl"
    if not path.is_file():
        return out
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        record = json.loads(line)
        out[(record["task"], record["arm"], int(record["run"]), record["case"])] = record
    return out


def digit_hit(number: str, text: str) -> bool:
    """Match a number only on its own digit boundaries.

    A bare substring makes "1" hit inside "19600" and "300" inside "3000",
    inflating recall. The lookbehind also rejects a leading decimal point so
    "0.11" cannot hit inside "10.11".
    """
    pattern = r"(?<![\d.])" + re.escape(number) + r"(?![\d.])"
    return re.search(pattern, text) is not None


def keypoint_hit(answer: str, keypoint: dict) -> bool:
    """A keypoint is recalled when its numeric facts appear, or, for facts with
    no digits, when one of its frozen source spans appears.

    The gold spans are verbatim source text, so a paraphrase must not be
    counted as a miss: digits are the fact that survives paraphrase, and a
    keypoint without digits is scored on any span so one paraphrase of the
    same fact still counts.
    """
    numbers = number_tokens(keypoint["text"])
    if numbers:
        plain = answer.replace(",", "")
        return all(digit_hit(n, plain) for n in numbers)
    spans = keypoint.get("match") or []
    return any(norm(span) in answer for span in spans)


def cite_stats(answer: str, keypoint: dict) -> tuple[bool, list[int]]:
    """(has_any_marker, wrong_markers) for the claim stating this keypoint."""
    sentences = [s for s in SENTENCE_SPLIT.split(answer) if s.strip()]
    for sentence in sentences:
        if not keypoint_hit(norm(sentence), keypoint):
            continue
        markers = [int(m) for m in MARKER.findall(sentence)]
        if not markers:
            return False, []
        wrong = [m for m in markers if m not in keypoint["support"]]
        bad = [m for m in markers if not 1 <= m <= RESULT_COUNT]
        return True, wrong + bad
    return False, []


def case_metrics(answer: str, record: dict) -> dict:
    abstained = "INSUFFICIENT" in answer.upper()
    keypoints = record["gold"]["keypoints"]
    hits = [kp for kp in keypoints if keypoint_hit(norm(answer), kp)]
    recall = len(hits) / len(keypoints) if keypoints else None
    all_markers = [int(m) for m in MARKER.findall(answer)]
    resolvable = [m for m in all_markers if 1 <= m <= RESULT_COUNT]
    validity = len(resolvable) / len(all_markers) if all_markers else None
    hallucinated = any(not 1 <= m <= RESULT_COUNT for m in all_markers)
    claims = [cite_stats(answer, kp) for kp in hits]
    with_marker = [c for c in claims if c[0]]
    precision = None
    if claims:
        precision = sum(1 for c in with_marker if not c[1]) / len(claims)
    completeness = None
    if claims:
        completeness = len(with_marker) / len(claims)
    return {
        "abstained": abstained,
        "gold_abstain": record["gold"]["abstain"],
        "abstain_correct": abstained == record["gold"]["abstain"],
        "recall": recall,
        "markers": len(all_markers),
        "validity": validity,
        "hallucinated": hallucinated,
        "precision": precision,
        "completeness": completeness,
        "emptied": not answer.strip(),
    }


def fetch_pick(answer: str) -> int | None | bool:
    text = answer.strip().upper()
    if re.search(r"FETCH:\s*NONE", text):
        return None
    found = re.findall(r"FETCH:\s*\[?(\d+)\]?", text)
    return int(found[-1]) if found else False


def t2_metrics(answer: str, record: dict) -> dict:
    pick = fetch_pick(answer)
    gold = record["gold"]
    targets = (gold.get("fetch") or {}).get("targets") or []
    if targets:
        return {"pick": pick, "correct": isinstance(pick, int) and pick in targets}
    if gold["abstain"]:
        return {"pick": pick, "correct": pick is None}
    return {"pick": pick, "correct": False}


def mean(values: list[float | None]) -> float | None:
    present = [v for v in values if v is not None]
    return sum(present) / len(present) if present else None


def aggregate(task: str, arm: str, cases: dict, run: int = 1) -> dict:
    answers = load_answers()
    per_case = {}
    for (t, a, r, cid), entry in answers.items():
        if t != task or a != arm or r != run:
            continue
        record = cases.get(cid)
        if record is None:
            continue
        answer = entry.get("answer") or ""
        if task == "t2":
            per_case[cid] = t2_metrics(answer, record)
        else:
            per_case[cid] = case_metrics(answer, record)
    return {"arm": arm, "task": task, "run": run, "cases": per_case}


def payload_tokens() -> dict:
    path = ROOT / "payloads" / "counts.json"
    if not path.is_file():
        raise SystemExit(
            "missing study/search-format/payloads/counts.json; "
            "run `python3 study/search-format/harness.py dry-run` first"
        )
    counts = json.loads(path.read_text(encoding="utf-8"))
    return {"arms": counts["arms"], "cases": counts["cases"]}


def bootstrap_diff(values_a: list[float], values_b: list[float], rounds: int = 4000) -> tuple[float, float]:
    """Paired bootstrap: one-sided 95% lower bound and point estimate of b - a."""
    assert len(values_a) == len(values_b) and values_a
    rng = random.Random(20261209)
    n = len(values_a)
    point = sum(values_b) / n - sum(values_a) / n
    diffs = []
    for _ in range(rounds):
        sample = [rng.randrange(n) for _ in range(n)]
        diffs.append(sum(values_b[i] for i in sample) / n - sum(values_a[i] for i in sample) / n)
    diffs.sort()
    return diffs[int(0.05 * rounds)], point


def usage(task: str, arm: str, run: int = 1) -> dict:
    answers = load_answers()
    entries = [
        entry
        for (t, a, r, _cid), entry in answers.items()
        if t == task and a == arm and r == run
    ]
    return {
        "cases": len(entries),
        "prompt_tokens": sum(entry.get("prompt_tokens") or 0 for entry in entries),
        "completion_tokens": sum(entry.get("completion_tokens") or 0 for entry in entries),
    }


def stability_agreement(arm: str) -> float | None:
    answers = load_answers()
    first = {
        cid: entry.get("answer") or ""
        for (t, a, r, cid), entry in answers.items()
        if t == "t1" and a == arm and r == 1
    }
    second = {
        cid: entry.get("answer") or ""
        for (t, a, r, cid), entry in answers.items()
        if t == "stability" and a == arm and r == 2
    }
    shared = sorted(set(first) & set(second))
    if not shared:
        return None
    same = sum(1 for cid in shared if norm(first[cid]) == norm(second[cid]))
    return same / len(shared)


def saving_bootstrap(case_ids: list[str], arm: str, rounds: int = 4000) -> tuple[float, float]:
    counts = payload_tokens()["cases"]
    rng = random.Random(20261209)
    savings = []
    for _ in range(rounds):
        sample = [rng.choice(case_ids) for _ in case_ids]
        total_a = sum(counts[cid]["a0"]["payload_tokens"] for cid in sample)
        total_b = sum(counts[cid][arm]["payload_tokens"] for cid in sample)
        savings.append(1 - total_b / total_a)
    savings.sort()
    total_a = sum(counts[cid]["a0"]["payload_tokens"] for cid in case_ids)
    total_b = sum(counts[cid][arm]["payload_tokens"] for cid in case_ids)
    return savings[int(0.05 * rounds)], 1 - total_b / total_a


def evaluate_gates(arm: str, report: dict) -> dict:
    rows = report["arms"][arm]
    vs = rows.get("vs_a0") or {}
    base = report["arms"]["a0"]
    abstain_cases = [cid for cid in report["abstain_cases"] if cid in report["primary_cases"]]
    checks = {
        "saving_ge_20pct": vs.get("saving", 0) >= 0.20,
        "saving_lower_gt_0": vs.get("saving_lower", -1) > 0,
        "recall_lower_gt_minus_5pt": vs.get("recall_lower", -1) > -0.05,
        "precision_lower_gt_minus_5pt": vs.get("precision_lower", -1) > -0.05,
        "validity_not_below_a0": (rows["t1"]["validity"] or 0) >= (base["t1"]["validity"] or 0),
        "hallucination_not_above_a0": rows["t1"]["hallucinated_rate"] <= base["t1"]["hallucinated_rate"],
        "abstention_not_below_a0": rows["t1"]["abstain_accuracy"] >= base["t1"]["abstain_accuracy"],
        "abstention_exact_on_abstain_cases": all(
            rows["cases"][cid]["abstain_correct"] for cid in abstain_cases
        ),
    }
    return {"arm": arm, "checks": checks, "qualifies": all(checks.values())}


def main() -> int:
    argparse.ArgumentParser().parse_args()
    counts = payload_tokens()
    cases = load_cases()
    report = {"payload": {}, "payload_source": counts, "arms": {}, "gates": {}}
    case_ids = sorted(cases)
    report["abstain_cases"] = [cid for cid in case_ids if cases[cid]["gold"]["abstain"]]
    print(f"cases: {len(cases)}")
    for arm in ARMS:
        report["payload"][arm] = {
            "total_tokens": counts["arms"][arm]["total_payload_tokens"],
            "mean_tokens": counts["arms"][arm]["mean_payload_tokens"],
        }
        print(f"payload {arm:>2}: total {report['payload'][arm]['total_tokens']:6d} tokens  mean {report['payload'][arm]['mean_tokens']:7.1f}")
    for arm in ARMS:
        t1 = aggregate("t1", arm, cases)
        vals = t1["cases"]
        primary = {cid: v for cid, v in vals.items() if not cid.startswith("liv-")}
        live = {cid: v for cid, v in vals.items() if cid.startswith("liv-")}
        metrics = {
            "recall": mean([v["recall"] for v in primary.values()]),
            "validity": mean([v["validity"] for v in primary.values()]),
            "precision": mean([v["precision"] for v in primary.values()]),
            "completeness": mean([v["completeness"] for v in primary.values()]),
            "hallucinated_rate": mean([1.0 if v["hallucinated"] else 0.0 for v in primary.values()]),
            "abstain_accuracy": mean([1.0 if v["abstain_correct"] else 0.0 for v in primary.values()]),
            "empty_rate": mean([1.0 if v["emptied"] else 0.0 for v in primary.values()]),
        }
        live_metrics = {
            "recall": mean([v["recall"] for v in live.values()]),
            "precision": mean([v["precision"] for v in live.values()]),
            "validity": mean([v["validity"] for v in live.values()]),
        }
        t2 = aggregate("t2", arm, cases)
        t2_acc = mean([1.0 if v["correct"] else 0.0 for v in t2["cases"].values()])
        report["arms"][arm] = {
            "t1": metrics,
            "live": live_metrics,
            "t2_accuracy": t2_acc,
            "t2_cases": t2["cases"],
            "usage_t1": usage("t1", arm),
            "stability_agreement": stability_agreement(arm),
            "cases": t1["cases"],
        }
        stability = report["arms"][arm]["stability_agreement"]
        stability_text = "n/a" if stability is None else f"{stability:.3f}"
        print(
            f"{arm:>2}: recall {metrics['recall']:.3f} precision {metrics['precision']:.3f} "
            f"completeness {metrics['completeness']:.3f} validity {metrics['validity']:.3f} "
            f"halluc {metrics['hallucinated_rate']:.3f} abstain {metrics['abstain_accuracy']:.3f} "
            f"t2 {t2_acc:.3f} stability {stability_text} "
            f"prompt_tokens {report['arms'][arm]['usage_t1']['prompt_tokens']}"
        )
    primary = [cid for cid in case_ids if not cid.startswith("liv-")]
    report["primary_cases"] = primary
    base = report["arms"]["a0"]["cases"]
    for arm in ARMS[1:]:
        rows = report["arms"][arm]["cases"]
        shared = sorted(cid for cid in primary if cid in base and cid in rows)
        recall_pairs = [(base[c]["recall"], rows[c]["recall"]) for c in shared
                        if base[c]["recall"] is not None and rows[c]["recall"] is not None]
        recall_a = [p[0] for p in recall_pairs]
        recall_b = [p[1] for p in recall_pairs]
        prec_pairs = [(base[c]["precision"], rows[c]["precision"]) for c in shared
                      if base[c]["precision"] is not None and rows[c]["precision"] is not None]
        prec_a = [p[0] for p in prec_pairs]
        prec_b = [p[1] for p in prec_pairs]
        lr, dr = bootstrap_diff(recall_a, recall_b)
        lp, dp = bootstrap_diff(prec_a, prec_b) if prec_a else (float("nan"), float("nan"))
        ls, plain = saving_bootstrap(primary, arm)
        print(f"vs a0 {arm:>2}: saving {plain:.1%} (lower95 {ls:.1%})  recall diff {dr:+.3f} (lower95 {lr:+.3f})  "
              f"precision diff {dp:+.3f} (lower95 {lp:+.3f})")
        report["arms"][arm]["vs_a0"] = {
            "saving": plain, "saving_lower": ls,
            "recall_diff": dr, "recall_lower": lr,
            "precision_diff": dp, "precision_lower": lp,
        }
    # A0 is the baseline: [vs_a0] does not exist, so a gate verdict for it is a
    # row of failing sentinels and means nothing.
    for arm in ARMS[1:]:
        gate = evaluate_gates(arm, report)
        report["gates"][arm] = gate
        failed = [name for name, ok in gate["checks"].items() if not ok]
        print(f"gate {arm:>2}: {'QUALIFIES' if gate['qualifies'] else 'rejected'}"
              + (f" (failed: {', '.join(failed)})" if failed else ""))
    (ROOT / "summary.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print("wrote study/search-format/summary.json (gitignored)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
