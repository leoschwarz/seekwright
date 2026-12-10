#!/usr/bin/env python3
"""Freeze the shipped prompt bundle (P0) from a git revision.

The baseline must be the bytes the server actually advertises, not a retyped
copy. This reads the two committed pins that `dune runtest` holds equal to the
library -- the MCP instructions and the `tools/list` reply -- at a named
revision, so P0 stays the pre-trim baseline even after `lib/prompts.ml` moves.

Usage:
  python3 study/prompt-trimming/gen_p0.py --rev 0c27951
"""

import argparse
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent
REPO = ROOT.parent.parent


def show(rev: str, path: str) -> str:
    done = subprocess.run(
        ["git", "-C", str(REPO), "show", f"{rev}:{path}"],
        capture_output=True,
        text=True,
    )
    if done.returncode != 0:
        detail = (done.stderr or done.stdout).strip().splitlines()
        print(
            f"gen_p0: cannot read {path} at {rev!r}: {detail[-1] if detail else 'git show failed'}",
            file=sys.stderr,
        )
        sys.exit(1)
    return done.stdout


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--rev",
        required=True,
        help="git revision holding the pre-change baseline pins (recorded in bundles/p0.json)",
    )
    args = parser.parse_args()

    instructions = show(args.rev, "ocaml-tools/server_instructions.expected")
    smoke = show(args.rev, "bin/smoke.expected")

    tools = None
    for line in smoke.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            message = json.loads(line)
        except json.JSONDecodeError:
            continue
        result = message.get("result") or {}
        if "tools" in result:
            tools = result["tools"]
    if tools is None:
        print("gen_p0: no tools/list reply in bin/smoke.expected", file=sys.stderr)
        return 1

    bundle = {
        "meta": {"base_rev": args.rev, "source": "committed gate pins"},
        "instructions": instructions,
        "tools": tools,
    }
    out = ROOT / "bundles" / "p0.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(bundle, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"wrote {out.relative_to(REPO)} from {args.rev}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
