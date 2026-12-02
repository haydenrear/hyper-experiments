#!/usr/bin/env python3
"""Read what a run DID, from trace.jsonl, and keep the evidence.

    trace_summary.py --collect <results-dir>     after run.sh: reads
                                                 <results-dir>/result.json
    trace_summary.py <trace.jsonl> [...]         summarise traces directly
    trace_summary.py --excerpt <trace.jsonl>     a small, readable excerpt, with
                                                 the operator's paths scrubbed

A score says none of this: which tools were called and how often, how many
turns, how the run ended, and what each hook exited with. plugin_evals.md §2:
"Read the trace before you believe a score."

--collect opens each kept sandbox (chmod, as the CLI's own notice says to),
copies trace.jsonl, the fixture log and the verifier log next to result.json
as run-<case>-<n>/, and prints one line per run. It never runs git inside a
kept directory.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import stat
import sys
from collections import Counter
from pathlib import Path


def events(path: Path):
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if line:
                try:
                    yield json.loads(line)
                except json.JSONDecodeError:
                    continue


def summarise(path: Path) -> dict:
    tools = Counter()
    hooks = []
    result = {}
    skills = []
    for ev in events(path):
        kind, sub = ev.get("type"), ev.get("subtype")
        if kind == "system" and sub == "hook_response":
            hooks.append((ev.get("hook_event"), ev.get("exit_code")))
        elif kind == "assistant":
            for block in ev.get("message", {}).get("content", []):
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    tools[block.get("name")] += 1
                    if block.get("name") == "Skill":
                        skills.append((block.get("input") or {}).get("skill"))
        elif kind == "result":
            result = ev
    return {
        "trace": str(path),
        "tool_calls": dict(sorted(tools.items())),
        "tool_calls_total": sum(tools.values()),
        "skills_invoked": skills,
        "turns": result.get("num_turns"),
        "ended": result.get("terminal_reason") or result.get("subtype") or "NO RESULT EVENT",
        "result_subtype": result.get("subtype"),
        "cost_usd": result.get("total_cost_usd"),
        "hooks": hooks,
    }


def line(s: dict) -> str:
    calls = " ".join(f"{k}={v}" for k, v in s["tool_calls"].items()) or "none"
    hooks = " ".join(f"{e}:{c}" for e, c in s["hooks"]) or "NO HOOK EVENTS"
    return (f"tools[{s['tool_calls_total']}]: {calls} | turns: {s['turns']} | "
            f"ended: {s['ended']} | cost: {s['cost_usd']} | hooks: {hooks}")


def clip(text, n=600) -> str:
    text = text if isinstance(text, str) else json.dumps(text)
    return text if len(text) <= n else text[:n] + f" ...[{len(text) - n} more chars]"


def scrub(text: str) -> str:
    """Excerpts are committed; nothing machine-specific is. Longest path first."""
    repo = str(Path(__file__).resolve().parents[4])
    for real, label in sorted(((repo, "<repo>"), (str(Path.home()), "<operator-home>")),
                              key=lambda pair: -len(pair[0])):
        text = text.replace(real, label)
    # `ls -l` owner columns and the like.
    return re.sub(r"\b" + re.escape(Path.home().name) + r"\b", "<operator>", text)


def excerpt(path: Path) -> None:
    """Hook exits, every tool call with its input, clipped results, the ending."""
    import builtins
    print = lambda s: builtins.print(scrub(s))  # noqa: A001,E731 - scrub every line
    for ev in events(path):
        kind, sub = ev.get("type"), ev.get("subtype")
        if kind == "system" and sub == "hook_response":
            print(json.dumps({"hook": ev.get("hook_event"), "exit_code": ev.get("exit_code"),
                              "stdout": clip(ev.get("stdout", ""), 300),
                              "stderr": clip(ev.get("stderr", ""), 300)}))
        elif kind == "system" and sub == "init":
            print(json.dumps({"init": {"cwd": ev.get("cwd"), "skills": ev.get("skills"),
                                       "plugins": [p.get("name") for p in ev.get("plugins", [])],
                                       "model": ev.get("model")}}))
        elif kind in ("assistant", "user"):
            for block in ev.get("message", {}).get("content", []):
                if not isinstance(block, dict):
                    continue
                if block.get("type") == "tool_use":
                    print(json.dumps({"tool_use": block.get("name"), "input": clip(block.get("input"), 900)}))
                elif block.get("type") == "tool_result":
                    print(json.dumps({"tool_result": clip(block.get("content"), 2500),
                                      "is_error": block.get("is_error", False)}))
                elif block.get("type") == "text" and kind == "assistant":
                    print(json.dumps({"assistant_text": clip(block.get("text", ""), 4000)}))
        elif kind == "result":
            print(json.dumps({"result": {k: ev.get(k) for k in
                                         ("subtype", "terminal_reason", "num_turns", "total_cost_usd",
                                          "is_error", "permission_denials")}}))


def open_kept(kept: Path) -> None:
    for p in (kept, kept / "sealed"):
        if p.exists():
            os.chmod(p, stat.S_IRWXU)
    for root, dirs, files in os.walk(kept / "sealed"):
        for name in dirs + files:
            p = Path(root) / name
            if p.is_symlink():
                continue
            try:
                os.chmod(p, p.stat().st_mode | stat.S_IRUSR | (stat.S_IXUSR if p.is_dir() else 0))
            except OSError:
                pass


def collect(out: Path) -> int:
    data = json.loads((out / "result.json").read_text(encoding="utf-8"))
    print(f"trace: claude {data.get('claudeVersion')}, cost ${data.get('costUsd')}")
    for case in data.get("cases", []):
        for arm, runs in case.get("arms", {}).items():
            for n, run in enumerate(runs, 1):
                label = f"{case['name']} run {n}"
                trace = Path(run.get("tracePath") or "")
                if not trace.is_file():
                    print(f"trace: {label}: score {run.get('score')} -- NO TRACE at {trace}")
                    continue
                kept = trace.parent.parent
                dest = out / f"run-{case['name']}-{n}"
                dest.mkdir(exist_ok=True)
                shutil.copy(trace, dest / "trace.jsonl")
                try:
                    open_kept(kept)
                    home = kept / "sealed" / "home"
                    for src, name in ((home / ".eval-harness" / "place.log", "place.log"),
                                      (home / "cwd" / ".eval" / "verify.log", "verify.log")):
                        if src.is_file():
                            shutil.copy(src, dest / name)
                except OSError as e:
                    print(f"trace: {label}: could not open the kept sandbox: {e}")
                s = summarise(dest / "trace.jsonl")
                (dest / "summary.json").write_text(json.dumps(
                    {**s, "score": run.get("score"), "error": run.get("error"), "kept": str(kept),
                     "graders": {g["name"]: g["passed"] for g in run.get("graders", [])}}, indent=2) + "\n")
                red = [g["name"] for g in run.get("graders", []) if not g["passed"]]
                print(f"trace: {label}: score {run.get('score'):.2f} error={run.get('error')} | {line(s)}")
                if red:
                    print(f"trace:   red graders: {', '.join(red)}")
                print(f"trace:   kept sandbox {kept} ; evidence copied to {dest.name}/")
    return 0


def main(argv: list) -> int:
    if len(argv) >= 3 and argv[1] == "--collect":
        return collect(Path(argv[2]))
    if len(argv) == 3 and argv[1] == "--excerpt":
        excerpt(Path(argv[2]))
        return 0
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    for arg in argv[1:]:
        print(f"{arg}: {line(summarise(Path(arg)))}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
