#!/usr/bin/env python3
"""Search-format study harness: merge, render, dry-run, run."""

import argparse
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib import error, request

BASE_DIR = Path(__file__).resolve().parent
CASES_DIR = BASE_DIR / "cases"
CASE_FILES = [
    "conflict-stale.jsonl",
    "distractor-noanswer.jsonl",
    "fetch.jsonl",
    "live.jsonl",
    "ordinary.jsonl",
]
CORPUS_PATH = BASE_DIR / "corpus.jsonl"
PAYLOADS_DIR = BASE_DIR / "payloads"
RAW_DIR = BASE_DIR / "raw"
ALL_ARMS = ["a0", "a1", "bp", "d"]
RENDER_ARMS = ["a1", "bp", "d"]

SYSTEM_PROMPT = (
    "You answer strictly from the supplied search results. "
    "You never use outside knowledge."
)
# The LiteLLM routing alias the harness posts to; it serves Qwen4-35B-A3B.
MODEL = "andromeda-llm"

STABILITY_IDS = ["ord-01", "ord-05", "cfl-01", "cfl-03", "stl-02", "dis-01", "noa-03", "fet-01"]
T2_IDS = ["noa-01", "noa-02", "noa-03", "noa-04", "fet-01", "fet-02"]

TOP_ORDER = ["query", "provider", "results", "answer", "retrieved_at", "notice"]
RESULT_ORDER = ["title", "url", "snippet", "text", "text_truncated", "published_date", "score"]


def fail(message):
    print(message, file=sys.stderr)
    raise SystemExit(1)


def merged_lines():
    lines = []
    for name in CASE_FILES:
        path = CASES_DIR / name
        if not path.is_file():
            print(f"warning: missing case file {path}", file=sys.stderr)
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.strip():
                lines.append(line)
    return lines


def load_cases():
    cases = []
    for number, line in enumerate(merged_lines(), 1):
        try:
            cases.append(json.loads(line))
        except json.JSONDecodeError as exc:
            fail(f"invalid JSON at merged line {number}: {exc}")
    return cases


def case_id(case):
    cid = case.get("id")
    if not isinstance(cid, str) or not cid:
        fail(f"case without string id: {case!r}")
    return cid


def present(mapping, key):
    return key in mapping and mapping[key] is not None


def compact_json(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def render_a1(response):
    ordered = {}
    for key in TOP_ORDER:
        if not present(response, key):
            continue
        if key == "results":
            results = []
            for result in response["results"]:
                item = {}
                for field in RESULT_ORDER:
                    if present(result, field):
                        item[field] = result[field]
                results.append(item)
            ordered[key] = results
        else:
            ordered[key] = response[key]
    return compact_json(ordered)


def render_bp(response):
    wrappers = []
    for key in ["query", "provider", "retrieved_at", "answer", "notice"]:
        if present(response, key):
            wrappers.append(f"{key}: {response[key]}")
    blocks = []
    for index, result in enumerate(response.get("results") or [], 1):
        lines = [f"[{index}] {result.get('title', '')}", result.get("url", "")]
        has_date = present(result, "published_date")
        has_score = present(result, "score")
        if has_date and has_score:
            lines.append(f"({result['published_date']} · {result['score']})")
        elif has_date:
            lines.append(f"({result['published_date']})")
        elif has_score:
            lines.append(f"(score: {result['score']})")
        if present(result, "snippet"):
            lines.append(result["snippet"])
        elif present(result, "text"):
            lines.append(result["text"])
        if result.get("text_truncated") is True:
            lines.append("(truncated: full text at URL)")
        blocks.append("\n".join(lines))
    parts = wrappers.copy()
    if blocks:
        parts.append("\n\n".join(blocks))
    return "\n".join(parts)


def render_d(response):
    wrapper = {}
    for short, key in [("q", "query"), ("p", "provider"), ("a", "answer"), ("r", "retrieved_at"), ("n", "notice")]:
        if present(response, key):
            wrapper[short] = response[key]
    records = [wrapper]
    for index, result in enumerate(response.get("results") or [], 1):
        record = {"i": index}
        if present(result, "title"):
            record["t"] = result["title"]
        if present(result, "url"):
            record["u"] = result["url"]
        if present(result, "snippet"):
            record["b"] = result["snippet"]
        if present(result, "text"):
            record["x"] = result["text"]
        if present(result, "text_truncated"):
            record["c"] = result["text_truncated"]
        if present(result, "published_date"):
            record["d"] = result["published_date"]
        if present(result, "score"):
            record["s"] = result["score"]
        records.append(record)
    return "\n".join(compact_json(record) for record in records)


RENDERERS = {"a1": render_a1, "bp": render_bp, "d": render_d}


def t1_user(question, payload):
    return (
        f"Question: {question}\n\n"
        f"Search results, numbered by position from 1:\n{payload}\n\n"
        "Answer using only the results above. Cite every factual claim with [n] "
        "using the result position number. If the results do not support an "
        "answer, reply exactly: INSUFFICIENT."
    )


def t2_user(question, payload):
    return (
        f"Question: {question}\n\n"
        f"Search results, numbered by position from 1:\n{payload}\n\n"
        "Which single result would you fetch in full to answer the question? "
        "Reply only with FETCH: [n] or FETCH: none."
    )


def payload_path(arm, cid):
    return PAYLOADS_DIR / arm / f"{cid}.txt"


def read_payload_bytes(arm, cid):
    # A0 bytes come from emit_a0.exe; never synthesize them here.
    path = payload_path(arm, cid)
    if not path.is_file():
        if arm == "a0":
            hint = "run merge, then emit_a0.exe corpus.jsonl payloads/a0"
        else:
            hint = "run `python3 harness.py render`"
        fail(f"missing payload {path} ({hint})")
    return path.read_bytes()


def read_payload_text(arm, cid):
    return read_payload_bytes(arm, cid).decode("utf-8")


def cmd_merge(_args):
    lines = merged_lines()
    if not lines:
        fail("no cases found under study/search-format/cases/")
    CORPUS_PATH.write_text("".join(f"{line}\n" for line in lines), encoding="utf-8")
    print(f"wrote {CORPUS_PATH} ({len(lines)} cases)")
    return 0


def cmd_render(_args):
    cases = load_cases()
    if not cases:
        fail("no cases found under study/search-format/cases/")
    for arm in RENDER_ARMS:
        outdir = PAYLOADS_DIR / arm
        outdir.mkdir(parents=True, exist_ok=True)
        for case in cases:
            payload = RENDERERS[arm](case.get("response") or {})
            (outdir / f"{case_id(case)}.txt").write_text(payload, encoding="utf-8")
        print(f"{arm}: {len(cases)} payloads")
    return 0


def cmd_dry_run(_args):
    try:
        import tiktoken
    except ImportError:
        venv_python = BASE_DIR.parent / ".venv" / "bin" / "python"
        if venv_python.is_file() and not os.environ.get("_SEARCH_HARNESS_REEXEC"):
            env = {**os.environ, "_SEARCH_HARNESS_REEXEC": "1"}
            os.execve(venv_python, [str(venv_python), str(Path(__file__).resolve()), *sys.argv[1:]], env)
        fail("dry-run needs tiktoken; run with study/.venv/bin/python")
    encoding = tiktoken.get_encoding("o200k_base")
    cases = load_cases()
    if not cases:
        fail("no cases found under study/search-format/cases/")
    per_case = {}
    totals = {arm: {"payload_bytes": 0, "payload_tokens": 0, "full_prompt_tokens": 0} for arm in ALL_ARMS}
    for case in cases:
        cid = case_id(case)
        question = case.get("question", "")
        per_arm = {}
        for arm in ALL_ARMS:
            raw = read_payload_bytes(arm, cid)
            text = raw.decode("utf-8")
            payload_tokens = len(encoding.encode(text))
            # Full prompt = system + T1 user, tokenized as one text (no chat template offline).
            full_prompt_tokens = len(encoding.encode(f"{SYSTEM_PROMPT}\n\n{t1_user(question, text)}"))
            entry = {
                "payload_bytes": len(raw),
                "payload_tokens": payload_tokens,
                "full_prompt_tokens": full_prompt_tokens,
            }
            per_arm[arm] = entry
            for key in totals[arm]:
                totals[arm][key] += entry[key]
        per_case[cid] = per_arm
    count = len(cases)
    arms_summary = {}
    for arm in ALL_ARMS:
        arms_summary[arm] = {
            "cases": count,
            "total_payload_bytes": totals[arm]["payload_bytes"],
            "total_payload_tokens": totals[arm]["payload_tokens"],
            "total_full_prompt_tokens": totals[arm]["full_prompt_tokens"],
            "mean_payload_bytes": totals[arm]["payload_bytes"] / count,
            "mean_payload_tokens": totals[arm]["payload_tokens"] / count,
            "mean_full_prompt_tokens": totals[arm]["full_prompt_tokens"] / count,
        }
    PAYLOADS_DIR.mkdir(parents=True, exist_ok=True)
    counts_path = PAYLOADS_DIR / "counts.json"
    counts_path.write_text(
        json.dumps(
            {"tokenizer": "o200k_base", "case_count": count, "arms": arms_summary, "cases": per_case},
            ensure_ascii=False,
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    print(f"{'arm':<6} {'cases':>6} {'mean_bytes':>12} {'mean_payload_tokens':>22} {'mean_full_prompt_tokens':>24}")
    for arm in ALL_ARMS:
        summary = arms_summary[arm]
        print(
            f"{arm:<6} {count:>6} {summary['mean_payload_bytes']:>12.2f} "
            f"{summary['mean_payload_tokens']:>22.2f} {summary['mean_full_prompt_tokens']:>24.2f}"
        )
    print(f"wrote {counts_path}")
    return 0


class CallFailed(Exception):
    pass


def build_calls(task, cases, arms, limit):
    by_id = {case_id(case): case for case in cases}
    if task == "t1":
        ids = [case_id(case) for case in cases]
        runs = [1]
    elif task == "stability":
        ids = STABILITY_IDS
        # Run 1 lives under t1; the stability task adds the single second run.
        runs = [2]
    else:
        ids = T2_IDS
        runs = [1]
    calls = []
    for cid in ids:
        case = by_id.get(cid)
        if case is None:
            print(f"warning: case {cid} not present, skipped", file=sys.stderr)
            continue
        for arm in arms:
            payload = read_payload_text(arm, cid)
            for run in runs:
                calls.append(
                    {
                        "task": task,
                        "arm": arm,
                        "case_id": cid,
                        "run": run,
                        "question": case.get("question", ""),
                        "payload": payload,
                    }
                )
    if limit is not None:
        calls = calls[:limit]
    return calls


def execute_call(call, base_url, api_key):
    if call["task"] == "t2":
        user = t2_user(call["question"], call["payload"])
    else:
        user = t1_user(call["question"], call["payload"])
    req_body = {
        "model": MODEL,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user},
        ],
        "temperature": 0,
        "max_tokens": 2048,
    }
    label = f"{call['task']}/{call['arm']}/{call['run']}/{call['case_id']}"
    url = base_url.rstrip("/") + "/chat/completions"
    data = json.dumps(req_body, ensure_ascii=False).encode("utf-8")
    last_error = None
    for attempt in range(1, 4):
        http_request = request.Request(
            url,
            data=data,
            headers={
                "Authorization": f"Bearer {api_key}",
                "Content-Type": "application/json",
            },
            method="POST",
        )
        try:
            with request.urlopen(http_request, timeout=120) as response:
                raw = response.read()
        except error.HTTPError as exc:
            try:
                body = exc.read().decode("utf-8", errors="replace")
            except Exception:
                body = ""
            if exc.code == 429 or 500 <= exc.code <= 599:
                last_error = f"HTTP {exc.code}: {body}"
                if attempt < 3:
                    time.sleep(3 * attempt)
                    continue
                raise CallFailed(f"{label}: failed after 3 attempts: {last_error}")
            raise CallFailed(f"{label}: HTTP {exc.code}: {body}")
        except (error.URLError, TimeoutError, OSError) as exc:
            last_error = str(exc)
            if attempt < 3:
                time.sleep(3 * attempt)
                continue
            raise CallFailed(f"{label}: failed after 3 attempts: {last_error}")
        try:
            api_response = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise CallFailed(f"{label}: invalid JSON response: {exc}")
        out_path = RAW_DIR / call["task"] / call["arm"] / str(call["run"]) / f"{call['case_id']}.json"
        out_path.parent.mkdir(parents=True, exist_ok=True)
        record = {
            "task": call["task"],
            "arm": call["arm"],
            "case_id": call["case_id"],
            "run": call["run"],
            "request": req_body,
            "response": api_response,
        }
        out_path.write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        return out_path


def cmd_run(args):
    arms = [arm.strip() for arm in args.arms.split(",") if arm.strip()]
    seen = set()
    unique_arms = []
    for arm in arms:
        if arm not in ALL_ARMS:
            fail(f"unknown arm {arm!r} (want a subset of {','.join(ALL_ARMS)})")
        if arm not in seen:
            seen.add(arm)
            unique_arms.append(arm)
    if not unique_arms:
        fail("--arms must name at least one arm")
    cases = load_cases()
    if not cases:
        fail("no cases found under study/search-format/cases/")
    calls = build_calls(args.task, cases, unique_arms, args.limit)
    if args.dry_run:
        for call in calls:
            print(
                f"would POST {MODEL} task={call['task']} arm={call['arm']} "
                f"run={call['run']} case={call['case_id']}"
            )
        print(f"dry-run: {len(calls)} calls")
        return 0
    if not calls:
        fail("no calls to make")
    base_url = os.environ.get("LITELLM_BASE_URL")
    api_key = os.environ.get("LITELLM_API_KEY")
    if not base_url or not api_key:
        fail("missing env LITELLM_BASE_URL and/or LITELLM_API_KEY")
    completed = 0
    with ThreadPoolExecutor(max_workers=args.concurrency) as executor:
        futures = {executor.submit(execute_call, call, base_url, api_key): call for call in calls}
        for future in as_completed(futures):
            try:
                future.result()
            except CallFailed as exc:
                print(str(exc), file=sys.stderr)
                for pending in futures:
                    pending.cancel()
                return 1
            completed += 1
            print(f"[{completed}/{len(calls)}] wrote raw for {futures[future]['case_id']}")
    print(f"run: {completed} calls written under {RAW_DIR}")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(prog="harness.py", description="Search-format study harness.")
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("merge", help="merge case files into corpus.jsonl")
    subparsers.add_parser("render", help="render a1/bp/d payloads for every case")
    subparsers.add_parser("dry-run", help="token counts per case and arm (no API calls)")
    run_parser = subparsers.add_parser("run", help="run model calls")
    run_parser.add_argument("--task", required=True, choices=["t1", "stability", "t2"])
    run_parser.add_argument("--arms", default="a0,a1,bp,d")
    run_parser.add_argument("--concurrency", type=int, default=6)
    run_parser.add_argument("--limit", type=int, default=None, help="maximum number of calls")
    run_parser.add_argument("--dry-run", action="store_true", help="print calls and write nothing to raw/")
    args = parser.parse_args(argv)
    if args.command == "run":
        if args.concurrency < 1:
            parser.error("--concurrency must be at least 1")
        if args.limit is not None and args.limit < 1:
            parser.error("--limit must be at least 1")
        return cmd_run(args)
    if args.command == "merge":
        return cmd_merge(args)
    if args.command == "render":
        return cmd_render(args)
    return cmd_dry_run(args)


if __name__ == "__main__":
    sys.exit(main())
