"""Checks the study corpus against the rules PLAN.md pre-registers.

The corpus is authored by several workers, so the invariants are enforced here
rather than trusted: five results per case, exactly one body field per result,
gold support positions that exist, and the per-type counts the plan fixes.
"""

from __future__ import annotations

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent
RESULTS = 5
SNIPPET_MAX = 500
TEXT_MAX = 2000
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
COUNTS = {
    # Six synthetic ordinary cases plus the two ordinary live-frozen ones.
    "ordinary": 8,
    "conflict": 4,
    "stale": 4,
    "distractor": 4,
    "no-answer": 4,
    "fetch": 2,
    "freshness": 1,
    "insufficient": 1,
}
RESULT_KEYS = {
    "title", "url", "snippet", "text", "text_truncated", "published_date", "score",
}
TOP_KEYS = {"query", "provider", "results", "answer", "retrieved_at", "notice"}


def walk_nulls(value, path, errors):
    if value is None:
        errors.append(f"{path}: null is forbidden on the wire")
    elif isinstance(value, dict):
        for key, inner in value.items():
            walk_nulls(inner, f"{path}.{key}", errors)
    elif isinstance(value, list):
        for index, inner in enumerate(value):
            walk_nulls(inner, f"{path}[{index}]", errors)


def check_case(record, errors):
    cid = record.get("id")
    if not isinstance(cid, str):
        errors.append("case without string id")
        return None
    q = f"{cid}"
    allowed_top = {"id", "type", "question", "response", "gold"}
    for key in record:
        if key not in allowed_top:
            errors.append(f"{q}: unexpected top-level key {key!r}")
    response = record.get("response") or {}
    gold = record.get("gold") or {}
    for key in response:
        if key not in TOP_KEYS:
            errors.append(f"{q}: unexpected response key {key!r}")
    if not isinstance(response.get("query"), str) or not response["query"]:
        errors.append(f"{q}: response.query missing")
    if not isinstance(response.get("provider"), str):
        errors.append(f"{q}: response.provider missing")
    if not isinstance(response.get("retrieved_at"), str):
        errors.append(f"{q}: response.retrieved_at missing")
    results = response.get("results")
    if not isinstance(results, list):
        errors.append(f"{q}: results missing")
        return cid
    if len(results) != RESULTS:
        errors.append(f"{q}: {len(results)} results, want {RESULTS}")
    urls = []
    for index, result in enumerate(results, 1):
        r = f"{q}.results[{index}]"
        for key in result:
            if key not in RESULT_KEYS:
                errors.append(f"{r}: unexpected key {key!r}")
        if not isinstance(result.get("title"), str) or not result["title"]:
            errors.append(f"{r}: title missing")
        elif len(result["title"]) > 80:
            errors.append(f"{r}: title {len(result['title'])} chars > 80")
        url = result.get("url")
        if not isinstance(url, str) or not url.startswith("https://"):
            errors.append(f"{r}: url missing or not https")
        else:
            urls.append(url)
        has_snippet = "snippet" in result
        has_text = "text" in result
        if has_snippet == has_text:
            errors.append(f"{r}: needs exactly one of snippet/text")
        if has_snippet:
            if not isinstance(result["snippet"], str):
                errors.append(f"{r}: snippet is not a string")
            elif len(result["snippet"]) > SNIPPET_MAX:
                errors.append(f"{r}: snippet {len(result['snippet'])} > {SNIPPET_MAX}")
        if has_text:
            if not isinstance(result["text"], str):
                errors.append(f"{r}: text is not a string")
            elif len(result["text"]) > TEXT_MAX:
                errors.append(f"{r}: text {len(result['text'])} > {TEXT_MAX}")
        if "text_truncated" in result and not has_text:
            errors.append(f"{r}: text_truncated without text")
        date = result.get("published_date")
        if date is not None and not DATE.match(date):
            errors.append(f"{r}: published_date {date!r} is not YYYY-MM-DD")
        score = result.get("score")
        if score is not None and not (isinstance(score, (int, float)) and 0 <= score <= 1):
            errors.append(f"{r}: score {score!r} outside 0..1")
    if len(set(urls)) != len(urls):
        errors.append(f"{q}: duplicate urls")
    keypoints = gold.get("keypoints")
    if not isinstance(keypoints, list):
        errors.append(f"{q}: gold.keypoints missing")
        keypoints = []
    for keypoint in keypoints:
        if not isinstance(keypoint.get("text"), str) or not keypoint["text"]:
            errors.append(f"{q}: keypoint without text")
        support = keypoint.get("support")
        if not isinstance(support, list) or not support:
            errors.append(f"{q}: keypoint {keypoint.get('id')} without support")
        else:
            for pos in support:
                if not isinstance(pos, int) or not 1 <= pos <= len(results):
                    errors.append(f"{q}: keypoint {keypoint.get('id')} support {pos} out of range")
    ctype = record.get("type")
    if ctype in {"no-answer", "insufficient"}:
        if keypoints:
            errors.append(f"{q}: {ctype} case must have no keypoints")
        if gold.get("abstain") is not True:
            errors.append(f"{q}: {ctype} case must set abstain true")
    elif ctype == "fetch":
        fetch = gold.get("fetch") or {}
        if not fetch.get("targets"):
            errors.append(f"{q}: fetch case without gold.fetch.targets")
        else:
            for pos in fetch["targets"]:
                if not isinstance(pos, int) or not 1 <= pos <= len(results):
                    errors.append(f"{q}: fetch target {pos} out of range")
        if gold.get("abstain") is not True:
            errors.append(f"{q}: fetch case answers INSUFFICIENT at T1, so abstain is true")
    elif gold.get("abstain") is not False:
        errors.append(f"{q}: answerable case must set abstain false")
    if not keypoints and ctype not in {"no-answer", "insufficient", "fetch"}:
        errors.append(f"{q}: answerable case without keypoints")
    return cid


def check_gold_matches(records: list[dict], errors: list[str]) -> None:
    """Every frozen match string must occur in one of its keypoint's support results.

    [score.py] trusts these spans for facts without digits, so a span that does
    not exist in the corpus would silently make a keypoint unrecallable.
    """
    path = ROOT / "gold-matches.json"
    if not path.is_file():
        return
    matches = json.loads(path.read_text(encoding="utf-8"))
    for record in records:
        cid = record.get("id")
        rows = matches.get(cid)
        if rows is None:
            errors.append(f"{cid}: no gold-matches entry")
            continue
        keypoints = (record.get("gold") or {}).get("keypoints") or []
        if len(rows) != len(keypoints):
            errors.append(f"{cid}: {len(rows)} match rows for {len(keypoints)} keypoints")
            continue
        results = (record.get("response") or {}).get("results") or []
        for index, (keypoint, spans) in enumerate(zip(keypoints, rows)):
            sources = []
            for pos in keypoint.get("support") or []:
                if isinstance(pos, int) and 1 <= pos <= len(results):
                    result = results[pos - 1]
                    for key in ("snippet", "text"):
                        value = result.get(key)
                        if isinstance(value, str):
                            sources.append(value)
            for span in spans:
                if not isinstance(span, str) or not any(span in source for source in sources):
                    errors.append(f"{cid}: keypoint {index} span {span!r} not in a supporting result")


def main() -> int:
    errors: list[str] = []
    paths = sorted(ROOT.glob("cases/*.jsonl"))
    if not paths:
        print("no case files under study/search-format/cases/")
        return 1
    seen: dict[str, str] = {}
    counts: dict[str, int] = {}
    records: list[dict] = []
    answers = notices = 0
    for path in paths:
        with open(path, encoding="utf-8") as handle:
            for lineno, line in enumerate(handle, 1):
                if not line.strip():
                    continue
                try:
                    record = json.loads(line)
                except json.JSONDecodeError as exc:
                    errors.append(f"{path}:{lineno}: not JSON: {exc}")
                    continue
                walk_nulls(record, f"{path}:{lineno}", errors)
                cid = check_case(record, errors)
                if cid is None:
                    continue
                if cid in seen:
                    errors.append(f"{cid}: duplicate id ({seen[cid]} and {path})")
                seen[cid] = path
                records.append(record)
                ctype = record.get("type")
                counts[ctype] = counts.get(ctype, 0) + 1
                response = record.get("response") or {}
                answers += 1 if "answer" in response else 0
                notices += 1 if "notice" in response else 0
    check_gold_matches(records, errors)
    for ctype, want in COUNTS.items():
        if counts.get(ctype, 0) != want:
            errors.append(f"type {ctype!r}: {counts.get(ctype, 0)} cases, want {want}")
    if answers != 4:
        errors.append(f"{answers} cases carry a provider answer, want 4")
    if notices != 4:
        errors.append(f"{notices} cases carry a notice, want 4")
    if errors:
        for error in errors:
            print("FAIL", error)
        print(f"\n{len(errors)} problems; corpus rejected")
        return 1
    print(f"OK {len(seen)} cases in {len(paths)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
