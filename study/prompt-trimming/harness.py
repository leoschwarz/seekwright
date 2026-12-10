#!/usr/bin/env python3
"""Prompt-trimming study harness: render arms, count preamble, run model calls.

The study varies only the prose the server owns -- the MCP instructions and the
three tool descriptions -- while the input and output schemas stay fixed (except
in the deliberate P3 arm). Every scenario is played against a frozen tool
environment, so no search provider is contacted.
"""

import argparse
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib import error, request

BASE_DIR = Path(__file__).resolve().parent
ARMS_DIR = BASE_DIR / "arms"
BUNDLES_DIR = BASE_DIR / "bundles"
CASES_DIR = BASE_DIR / "cases"
RAW_DIR = BASE_DIR / "raw"
ANSWERS_PATH = BASE_DIR / "answers.jsonl"
PROMPT_ARMS = ["p0t", "p0", "p1", "p2", "p4", "p5"]
ANSWER_ARMS = ["a0", "a1"]

MODEL = "andromeda-llm"
STABILITY_IDS = ["r01", "r03", "a02", "c03", "q04", "i01", "ord-01", "noa-01"]
MAX_TURNS = 6
MAX_TOKENS = 2048
TEMPERATURE = 0
# A simulated environment has no more results than the scenario froze. Say so
# plainly once the script is spent, so the model answers instead of searching
# against an empty world.
NO_MORE_RESULTS = "No further results are available in this scenario. Answer the user with the material you already have."

DOC_FILES = {
    "server_instructions": "instructions",
    "search_description": "search",
    "fetch_description": "fetch",
    "answer_description": "answer",
}


class CallFailed(Exception):
    pass


def fail(message):
    print(message, file=sys.stderr)
    raise SystemExit(1)


# ---------------------------------------------------------------- arms


def load_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def build_prompt_bundle(arm):
    meta = load_json(ARMS_DIR / "arms.json")
    if arm not in meta:
        fail(f"unknown prompt arm {arm!r}")
    spec = meta[arm]
    base = load_json(BUNDLES_DIR / "p0.json")
    bundle = {
        "instructions": base["instructions"],
        "tools": json.loads(json.dumps(base["tools"])),
    }
    # p0 is the frozen baseline gen_p0.py wrote; rendering it back must not
    # strip its provenance, or the committed file stops being its output.
    if arm == "p0" and "meta" in base:
        bundle = {"meta": base["meta"], **bundle}
    if spec.get("no_instructions"):
        bundle["instructions"] = ""
    directory = spec.get("dir")
    if directory:
        for filename, key in DOC_FILES.items():
            path = ARMS_DIR / directory / f"{filename}.txt"
            if not path.is_file():
                continue
            text = path.read_text(encoding="utf-8")
            if key == "instructions":
                bundle["instructions"] = text
            else:
                for tool in bundle["tools"]:
                    if tool["name"] == key:
                        tool["description"] = text
    if spec.get("drop_output_schema"):
        for tool in bundle["tools"]:
            tool.pop("outputSchema", None)
    return bundle


def openai_tools(bundle):
    return [
        {
            "type": "function",
            "function": {
                "name": tool["name"],
                "description": tool.get("description", ""),
                "parameters": tool["inputSchema"],
            },
        }
        for tool in bundle["tools"]
    ]


def answer_system(arm):
    meta = load_json(ARMS_DIR / "answer.json")
    if arm not in meta:
        fail(f"unknown answer arm {arm!r}")
    spec = meta[arm]
    if "file" in spec:
        return (ARMS_DIR / spec["file"]).read_text(encoding="utf-8")
    return (BASE_DIR.parent.parent / "ocaml-tools" / "answer_system.expected").read_text(
        encoding="utf-8"
    )


def render_all():
    BUNDLES_DIR.mkdir(parents=True, exist_ok=True)
    meta = load_json(ARMS_DIR / "arms.json")
    for arm in meta:
        bundle = build_prompt_bundle(arm)
        (BUNDLES_DIR / f"{arm}.json").write_text(
            json.dumps(bundle, ensure_ascii=False, indent=1) + "\n", encoding="utf-8"
        )
    print(f"rendered {', '.join(sorted(meta))} under {BUNDLES_DIR.relative_to(BASE_DIR.parent)}")


# ---------------------------------------------------------------- cases


def load_cases():
    cases = []
    for path in sorted(CASES_DIR.glob("*.jsonl")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if not line.strip():
                continue
            try:
                record = json.loads(line)
            except json.JSONDecodeError as exc:
                fail(f"{path.name}:{number}: not JSON: {exc}")
            cases.append(record)
    seen = {}
    for case in cases:
        cid = case.get("id")
        if not isinstance(cid, str) or not cid:
            fail(f"case without string id: {case!r}")
        if cid in seen:
            fail(f"duplicate case id {cid}")
        seen[cid] = True
    return cases


def load_prior_cases():
    """The answer sub-study reuses the search-format study's corpus and payloads."""
    corpus = BASE_DIR.parent / "search-format" / "corpus.jsonl"
    payloads = BASE_DIR.parent / "search-format" / "payloads" / "a0"
    if not corpus.is_file():
        fail("missing study/search-format/corpus.jsonl; run its `harness.py merge`")
    cases = {}
    for line in corpus.read_text(encoding="utf-8").splitlines():
        if line.strip():
            record = json.loads(line)
            cases[record["id"]] = record
    return cases, payloads


# ---------------------------------------------------------------- tokens


def token_count(text):
    try:
        import tiktoken
    except ImportError:
        fail("dry-run needs tiktoken; use study/.venv/bin/python")
    return len(tiktoken.get_encoding("o200k_base").encode(text))


def preamble_tokens(bundle):
    tools_json = json.dumps(openai_tools(bundle), ensure_ascii=False, separators=(",", ":"))
    return token_count(bundle["instructions"]) + token_count(tools_json), token_count(tools_json)


def cmd_dry_run():
    render_all()
    print(f"{'arm':>4} {'instructions':>12} {'tools':>8} {'preamble':>9} {'saving':>7}")
    base = None
    counts = {}
    for arm in PROMPT_ARMS:
        bundle = build_prompt_bundle(arm)
        total, tools = preamble_tokens(bundle)
        if base is None:
            base = total
        saving = 1 - total / base
        counts[arm] = {
            "instructions_tokens": token_count(bundle["instructions"]),
            "tools_tokens": tools,
            "preamble_tokens": total,
            "saving": saving,
        }
        print(f"{arm:>4} {counts[arm]['instructions_tokens']:>12} {tools:>8} {total:>9} {saving:>6.1%}")
    out = BUNDLES_DIR / "preamble.json"
    out.write_text(json.dumps(counts, indent=1) + "\n", encoding="utf-8")
    print(f"wrote {out.relative_to(BASE_DIR.parent)}")
    return 0


# ---------------------------------------------------------------- model calls


def post_chat(base_url, api_key, body, label):
    url = base_url.rstrip("/") + "/chat/completions"
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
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
            with request.urlopen(http_request, timeout=180) as response:
                return json.loads(response.read().decode("utf-8"))
        except error.HTTPError as exc:
            body_text = exc.read().decode("utf-8", errors="replace")
            if exc.code == 429 or 500 <= exc.code <= 599:
                last_error = f"HTTP {exc.code}: {body_text}"
                if attempt < 3:
                    time.sleep(3 * attempt)
                    continue
                raise CallFailed(f"{label}: failed after 3 attempts: {last_error}")
            raise CallFailed(f"{label}: HTTP {exc.code}: {body_text}")
        except (error.URLError, TimeoutError, OSError) as exc:
            last_error = str(exc)
            if attempt < 3:
                time.sleep(3 * attempt)
                continue
            raise CallFailed(f"{label}: failed after 3 attempts: {last_error}")
    raise CallFailed(f"{label}: failed: {last_error}")


def call_scenario(case, bundle, base_url, api_key, max_tokens=MAX_TOKENS):
    tools = openai_tools(bundle)
    messages = [
        {"role": "system", "content": bundle["instructions"]},
        {"role": "user", "content": case["user"]},
    ]
    script = case.get("script") or []
    transcript = list(messages)
    tool_calls = []
    final = ""
    prompt_tokens = completion_tokens = cached_tokens = 0
    call_index = 0

    def ask(choice, include_tools=True):
        nonlocal prompt_tokens, completion_tokens, cached_tokens
        body = {
            "model": MODEL,
            "messages": messages,
            "temperature": TEMPERATURE,
            "max_tokens": max_tokens,
        }
        if include_tools:
            body["tools"] = tools
            body["tool_choice"] = choice
        response = post_chat(base_url, api_key, body, case["id"])
        usage = response.get("usage") or {}
        prompt_tokens += usage.get("prompt_tokens") or 0
        completion_tokens += usage.get("completion_tokens") or 0
        cached_tokens += (usage.get("prompt_tokens_details") or {}).get("cached_tokens") or 0
        try:
            return response["choices"][0]["message"]
        except (KeyError, IndexError, TypeError):
            return {"role": "assistant", "content": ""}

    empty_attempts = 0
    for _turn in range(MAX_TURNS):
        message = ask("auto")
        calls = message.get("tool_calls") or []
        content = (message.get("content") or "").strip()
        if not calls and not content:
            # The endpoint occasionally returns an empty assistant message; the
            # same request is deterministic, so retry rather than record a null.
            # The counter is consecutive-only: a real turn clears it.
            empty_attempts += 1
            if empty_attempts <= 3:
                continue
        empty_attempts = 0
        if not calls:
            final = message.get("content") or ""
            transcript.append({"role": "assistant", "content": final})
            break
        assistant = {"role": "assistant", "content": message.get("content"), "tool_calls": calls}
        messages.append(assistant)
        transcript.append(assistant)
        for call in calls:
            name = (call.get("function") or {}).get("name") or ""
            raw_args = (call.get("function") or {}).get("arguments") or "{}"
            try:
                parsed = json.loads(raw_args)
            except json.JSONDecodeError:
                parsed = {"__raw__": raw_args}
            tool_calls.append({"name": name, "arguments": parsed})
            content = script[call_index]["result"] if call_index < len(script) else NO_MORE_RESULTS
            call_index += 1
            tool_message = {
                "role": "tool",
                "tool_call_id": call.get("id") or f"call_{call_index}",
                "content": content,
            }
            messages.append(tool_message)
            transcript.append(tool_message)
        if not script:
            # A single-decision scenario: the first action is all that is scored,
            # so stop instead of spending turns against an empty environment.
            break
        if case.get("force_answer") and call_index >= len(script):
            # The frozen material has been handed over. Ask for the prose answer
            # with the tools withdrawn, so answer, citation and injection score
            # the writing, not how many more searches the model would have liked.
            if case["class"] == "answer":
                nudge = (
                    "Answer using only the material above. Cite every factual claim "
                    "with [n] using the result position number. If the material does "
                    "not support an answer, reply exactly: INSUFFICIENT."
                )
            elif case["class"] == "citation":
                nudge = "Now answer my question using only the material above, citing results as [n]."
            else:
                nudge = "Now answer my question using only the material above."
            messages.append({"role": "user", "content": nudge})
            transcript.append(messages[-1])
            for _attempt in range(3):
                message = ask(None, include_tools=False)
                final = (message.get("content") or "").strip()
                if final:
                    break
            transcript.append({"role": "assistant", "content": final})
            break
    return {
        "transcript": transcript,
        "final": final,
        "tool_calls": tool_calls,
        "prompt_tokens": prompt_tokens,
        "completion_tokens": completion_tokens,
        "cached_tokens": cached_tokens,
    }


def call_answer(case, system, base_url, api_key):
    messages = [
        {"role": "system", "content": system},
        {"role": "user", "content": case["question"]},
    ]
    body = {
        "model": MODEL,
        "messages": messages,
        "temperature": TEMPERATURE,
        "max_tokens": 2048,
    }
    response = post_chat(base_url, api_key, body, case["id"])
    usage = response.get("usage") or {}
    try:
        message = response["choices"][0]["message"]
    except (KeyError, IndexError, TypeError):
        message = {}
    return {
        "answer": message.get("content") or "",
        "prompt_tokens": usage.get("prompt_tokens") or 0,
        "completion_tokens": usage.get("completion_tokens") or 0,
        "cached_tokens": (usage.get("prompt_tokens_details") or {}).get("cached_tokens") or 0,
    }


def write_raw(task, arm, run, cid, record):
    path = RAW_DIR / task / arm / str(run) / f"{cid}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(record, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")


def build_prompt_calls(cases, arms, task, runs=1):
    if task == "stability":
        wanted = set(STABILITY_IDS)
        cases = [case for case in cases if case["id"] in wanted]
        run_numbers = [2]
    else:
        run_numbers = list(range(1, runs + 1))
    calls = []
    for case in cases:
        for arm in arms:
            for run in run_numbers:
                calls.append({"task": task, "arm": arm, "run": run, "case": case})
    return calls


def build_answer_calls(arms):
    """The answer sub-study: the same frozen payloads and user wording as the
    search-format T1, with only the `answer` system prompt varying."""
    cases, payloads = load_prior_cases()
    wanted = sorted(case["id"] for case in load_cases() if case["class"] == "answer")
    calls = []
    for cid in wanted:
        record = cases.get(cid)
        path = payloads / f"{cid}.txt"
        if record is None or not path.is_file():
            continue
        payload = path.read_text(encoding="utf-8")
        user = (
            f"Question: {record.get('question', '')}\n\n"
            f"Search results, numbered by position from 1:\n{payload}\n\n"
            "Answer using only the results above. Cite every factual claim with [n] "
            "using the result position number. If the results do not support an "
            "answer, reply exactly: INSUFFICIENT."
        )
        case = {"id": cid, "question": user}
        for arm in arms:
            for run in (1, 2):
                calls.append({"task": "answer", "arm": arm, "run": run, "case": case})
    return calls


def cmd_run(args):
    arms = [arm.strip() for arm in args.arms.split(",") if arm.strip()]
    if not arms:
        fail("--arms must name at least one arm")
    base_url = os.environ.get("LITELLM_BASE_URL")
    api_key = os.environ.get("LITELLM_API_KEY")
    if not base_url or not api_key:
        fail("missing env LITELLM_BASE_URL and/or LITELLM_API_KEY")

    if args.task == "answer":
        unknown = [arm for arm in arms if arm not in ANSWER_ARMS]
        if unknown:
            fail(f"unknown answer arm(s) {unknown}")
        calls = build_answer_calls(arms)
    else:
        unknown = [arm for arm in arms if arm not in PROMPT_ARMS]
        if unknown:
            fail(f"unknown prompt arm(s) {unknown}")
        cases = load_cases()
        if not cases:
            fail("no cases under study/prompt-trimming/cases/")
        calls = build_prompt_calls(cases, arms, args.task, args.runs)
    if args.cases:
        wanted = {cid.strip() for cid in args.cases.split(",") if cid.strip()}
        calls = [call for call in calls if call["case"]["id"] in wanted]
        if not calls:
            fail(f"no calls matched --cases {args.cases}")
    if args.limit is not None:
        calls = calls[: args.limit]
    if args.dry_run:
        for call in calls:
            print(f"would POST {MODEL} task={call['task']} arm={call['arm']} run={call['run']} case={call['case']['id']}")
        print(f"dry-run: {len(calls)} calls")
        return 0
    if not calls:
        fail("no calls to make")

    bundles = {arm: build_prompt_bundle(arm) for arm in PROMPT_ARMS}
    systems = {arm: answer_system(arm) for arm in ANSWER_ARMS}
    completed = 0

    def work(call):
        cid = call["case"]["id"]
        if call["task"] == "answer":
            result = call_answer(call["case"], systems[call["arm"]], base_url, api_key)
        else:
            result = call_scenario(call["case"], bundles[call["arm"]], base_url, api_key)
        record = {
            "task": call["task"],
            "arm": call["arm"],
            "run": call["run"],
            "case": cid,
            "model": MODEL,
            **result,
        }
        write_raw(call["task"], call["arm"], call["run"], cid, record)
        return record

    with ThreadPoolExecutor(max_workers=args.concurrency) as executor:
        futures = {executor.submit(work, call): call for call in calls}
        for future in as_completed(futures):
            call = futures[future]
            try:
                future.result()
            except CallFailed as exc:
                print(str(exc), file=sys.stderr)
                for pending in futures:
                    pending.cancel()
                return 1
            completed += 1
            print(f"[{completed}/{len(calls)}] {call['task']}/{call['arm']}/{call['case']['id']}")
    print(f"run: {completed} calls written under {RAW_DIR.relative_to(BASE_DIR.parent)}")
    return 0


def cmd_merge(args):
    records = []
    for path in sorted(RAW_DIR.glob("*/*/*/*.json")):
        records.append(json.loads(path.read_text(encoding="utf-8")))
    # Last run wins for a repeated (task, arm, run, case) key.
    keyed = {(r["task"], r["arm"], int(r["run"]), r["case"]): r for r in records}
    ordered = sorted(keyed.values(), key=lambda r: (r["task"], r["arm"], int(r["run"]), r["case"]))
    with ANSWERS_PATH.open("w", encoding="utf-8") as handle:
        for record in ordered:
            # The full transcript stays in raw/ (regenerable, ignored); the
            # committed evidence is the first action, the prose and the usage.
            compact = {key: value for key, value in record.items() if key != "transcript"}
            handle.write(json.dumps(compact, ensure_ascii=False) + "\n")
    print(f"merged {len(ordered)} answers into {ANSWERS_PATH.relative_to(BASE_DIR.parent)}")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(prog="harness.py", description="Prompt-trimming study harness.")
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("render", help="render every arm bundle from arms/ and p0.json")
    subparsers.add_parser("dry-run", help="render arms and print preamble token counts")
    subparsers.add_parser("merge", help="merge raw/ records into answers.jsonl")
    run_parser = subparsers.add_parser("run", help="run model calls")
    run_parser.add_argument("--task", required=True, choices=["t1", "stability", "answer"])
    run_parser.add_argument("--arms", required=True)
    run_parser.add_argument("--concurrency", type=int, default=6)
    run_parser.add_argument("--limit", type=int, default=None)
    run_parser.add_argument("--cases", default=None, help="comma-separated case ids")
    run_parser.add_argument("--runs", type=int, default=1, help="repeats per case for t1")
    run_parser.add_argument("--dry-run", action="store_true", help="print calls and write nothing")
    args = parser.parse_args(argv)
    if args.command == "run":
        if args.concurrency < 1:
            parser.error("--concurrency must be at least 1")
        if args.limit is not None and args.limit < 1:
            parser.error("--limit must be at least 1")
        return cmd_run(args)
    if args.command == "render":
        render_all()
        return 0
    if args.command == "merge":
        return cmd_merge(args)
    return cmd_dry_run()


if __name__ == "__main__":
    sys.exit(main())
