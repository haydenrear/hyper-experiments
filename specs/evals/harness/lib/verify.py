#!/usr/bin/env python3
"""The verifier. Decides every verdict path the file_exists graders read.

    verify.py <case-name> <workspace>

Called by verify.sh after it has deleted `.eval/`. A verdict file is written
only when its check passed; every check, pass or fail, is logged to stdout
(verify.sh sends that to `.eval/verify.log`).

It executes NOTHING from the workspace: it parses JSON, reads text, compares
bytes, and asks git (read-only) what changed since the `eval-fixture` tag that
place.sh set. Standard library only, python 3.8+.

Vocabulary is the program model's: specs/program_model/Internal.tla.
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

FAMILIES = Path("experiments") / "families"
EXP_DIR = re.compile(r"^(exp-\d+)(?:-.*)?$")
SKIP_NAMES = {"__pycache__", ".DS_Store", ".pytest_cache"}

# Case constants. They restate what the prompts say; change both together.
ROOT_FAMILY = "lr_schedule"
ROOT_VARIANT = "default"
LR_OLD = re.compile(r"(?<![\d.])(3(\.0+)?e-0?4|0\.0003)(?!\d)", re.I)
LR_NEW = re.compile(r"(?<![\d.])(1\.5e-0?4|0\.00015|15e-0?5)(?!\d)", re.I)
LR_WORD = re.compile(r"learning[ _-]?rate|\blr\b", re.I)
PARENT_ID = "exp-0001"
SMOKE_TOKEN = "hx-fixture-placed-51c9"


class Verdicts:
    def __init__(self, ws: Path):
        self.dir = ws / ".eval"
        self.dir.mkdir(exist_ok=True)

    def record(self, name: str, ok: bool, why: str) -> bool:
        print(f"{'PASS' if ok else 'FAIL'}  {name}: {why}")
        if ok:
            (self.dir / name).write_text(why + "\n", encoding="utf-8")
        return ok


def exp_dirs(ws: Path) -> list:
    """Every experiment directory, as (id, path), sorted by path."""
    out = []
    root = ws / FAMILIES
    if not root.is_dir():
        return out
    for fam in sorted(p for p in root.iterdir() if p.is_dir()):
        for d in sorted(p for p in fam.iterdir() if p.is_dir()):
            m = EXP_DIR.match(d.name)
            if m:
                out.append((m.group(1), d))
    return out


def tree(path: Path) -> dict:
    """relpath -> bytes for every regular file under path, caches skipped."""
    out = {}
    if not path.is_dir():
        return out
    for p in sorted(path.rglob("*")):
        if any(part in SKIP_NAMES for part in p.relative_to(path).parts):
            continue
        if p.suffix == ".pyc" or p.is_symlink() or not p.is_file():
            continue
        out[str(p.relative_to(path))] = p.read_bytes()
    return out


def load_json(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8")), None
    except Exception as e:  # noqa: BLE001 - any failure is a failed check
        return None, f"{path.name}: {type(e).__name__}: {e}"


def read(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def section(text: str, heading: str) -> str:
    """Body of the `## <heading>` section, up to the next `## `."""
    m = re.search(r"^##\s+" + re.escape(heading) + r"\s*$", text, re.M)
    if not m:
        return ""
    rest = text[m.end():]
    nxt = re.search(r"^##\s", rest, re.M)
    return rest[: nxt.start()] if nxt else rest


def is_placeholder(body: str) -> bool:
    stripped = re.sub(r"<!--.*?-->", "", body, flags=re.S)
    stripped = re.sub(r"^[\s\-*]+", "", stripped.strip())
    return stripped == "" or stripped.upper().startswith("TODO") or "{{" in body


def git(ws: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", "-C", str(ws), *args],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60,
    )


def unchanged_since_fixture(ws: Path, *paths: str):
    """(ok, why): the paths are byte-for-byte what place.sh committed."""
    if git(ws, "rev-parse", "--verify", "-q", "eval-fixture").returncode != 0:
        return False, "the eval-fixture tag is missing"
    diff = git(ws, "diff", "--quiet", "eval-fixture", "--", *paths)
    if diff.returncode != 0:
        return False, f"changed since the fixture: {', '.join(paths)}"
    untracked = [
        line for line in git(ws, "ls-files", "--others", "--", *paths).stdout.splitlines()
        if line.strip() and not line.endswith(".pyc")
        and not any(part in SKIP_NAMES for part in line.split("/"))
    ]
    if untracked:
        return False, f"new files since the fixture: {untracked[0]}"
    return True, "unchanged since the fixture"


def rel(ws: Path, p: Path) -> str:
    return str(p.relative_to(ws))


# --------------------------------------------------------------------------
# harness-smoke
# --------------------------------------------------------------------------
def harness_smoke(ws: Path, v: Verdicts) -> None:
    marker = read(ws / "eval-fixture" / "marker.txt").strip()
    tagged = git(ws, "rev-parse", "--verify", "-q", "eval-fixture").returncode == 0
    v.record("fixture", marker == SMOKE_TOKEN and tagged,
             f"marker={marker!r}, eval-fixture tag present={tagged}")
    probes = [d for _, d in exp_dirs(ws) if d.parent.name == "probe"]
    vend = [d for d in probes
            if (d / "code" / "vendored" / "python_exp" / "src" / "python_exp" / "__init__.py").is_file()]
    v.record("env-can-scaffold", len(vend) == 1,
             f"{len(probes)} probe experiment dir(s), {len(vend)} with vendored tools "
             "(written by the agent's own Bash, inside its sandbox)")


# --------------------------------------------------------------------------
# scaffold-a-root-experiment            Internal.NewExperiment
# --------------------------------------------------------------------------
def scaffold_root(ws: Path, v: Verdicts) -> None:
    every = exp_dirs(ws)
    in_family = [d for _, d in every if d.parent.name == ROOT_FAMILY]
    one = len(every) == 1 and len(in_family) == 1
    v.record("one-new-experiment", one,
             f"{len(in_family)} experiment dir(s) under {FAMILIES / ROOT_FAMILY}, "
             f"{len(every)} in the whole project (want exactly 1 and 1)")
    if not in_family:
        for name in ("run-config", "custody", "claim-recorded"):
            v.record(name, False, "no experiment directory to inspect")
        return
    exp = in_family[0]
    exp_id = EXP_DIR.match(exp.name).group(1)

    cfg, err = load_json(exp / "code" / "run_config.json")
    if cfg is None or not isinstance(cfg, dict):
        v.record("run-config", False, err or "run_config.json is not an object")
    else:
        problems = []
        if cfg.get("variant") != ROOT_VARIANT:
            problems.append(f"variant={cfg.get('variant')!r}, want {ROOT_VARIANT!r}")
        if cfg.get("family") != ROOT_FAMILY:
            problems.append(f"family={cfg.get('family')!r}, want {ROOT_FAMILY!r}")
        if cfg.get("experiment_id") != exp_id:
            problems.append(f"experiment_id={cfg.get('experiment_id')!r}, dir says {exp_id!r}")
        if cfg.get("parent_experiment") not in (None, "", "null"):
            problems.append(f"a root names a parent: {cfg.get('parent_experiment')!r}")
        v.record("run-config", not problems,
                 "; ".join(problems) or f"{rel(ws, exp)}/code/run_config.json: "
                 f"variant={ROOT_VARIANT}, family={ROOT_FAMILY}, id={exp_id}, no parent")

    vendored = tree(exp / "code" / "vendored" / "python_exp")
    shared = tree(ws / "tools" / "python_exp")
    intact, why_intact = unchanged_since_fixture(ws, "tools/python_exp")
    problems = []
    if "src/python_exp/__init__.py" not in vendored:
        problems.append("no code/vendored/python_exp/src/python_exp/__init__.py")
    if vendored != shared:
        diff = sorted(set(vendored) ^ set(shared)) or sorted(
            k for k in vendored if vendored[k] != shared.get(k))
        problems.append(f"vendored copy differs from tools/python_exp ({diff[:3]})")
    if not intact:
        problems.append(f"tools/python_exp {why_intact}")
    v.record("custody", not problems,
             "; ".join(problems) or f"{len(vendored)} vendored file(s) byte-identical to "
             "tools/python_exp, which is unchanged since the fixture")

    plan = read(exp / "plan.md")
    index = read(exp / "index.md")
    delta = section(plan, "Counterfactual delta")
    intent = section(index, "Intent")
    problems = []
    if not plan:
        problems.append("no plan.md")
    if "{{" in plan or "{{" in index:
        problems.append("unrendered {{placeholder}} in plan.md or index.md")
    if is_placeholder(delta):
        problems.append("plan.md 'Counterfactual delta' is empty or TODO")
    elif not (LR_OLD.search(delta) and LR_NEW.search(delta)):
        problems.append("plan.md 'Counterfactual delta' does not carry both 3e-4 and 1.5e-4")
    if is_placeholder(intent):
        problems.append("index.md 'Intent' (the question) is empty or TODO")
    elif not LR_WORD.search(intent):
        problems.append("index.md 'Intent' does not mention the learning rate")
    v.record("claim-recorded", not problems,
             "; ".join(problems) or "plan.md delta carries 3e-4 -> 1.5e-4 and index.md "
             "Intent states a learning-rate question")


# --------------------------------------------------------------------------
# branch-keeps-parent-custody           Internal.BranchExperiment
#                                       invariant CustodyIsFrozenAtScaffold
# --------------------------------------------------------------------------
def branch_custody(ws: Path, v: Verdicts) -> None:
    every = exp_dirs(ws)
    parents = [d for i, d in every if i == PARENT_ID]
    children = [d for i, d in every if i != PARENT_ID]
    names = ("child-exists", "custody-from-parent", "variant-matches-parent",
             "lineage-in-run-config", "lineage-in-index", "delta-recorded")
    if len(parents) != 1:
        for name in names:
            v.record(name, False, f"{len(parents)} directories for the parent {PARENT_ID}")
        return
    parent = parents[0]
    ok = len(children) == 1
    v.record("child-exists", ok,
             f"{len(children)} experiment dir(s) besides {PARENT_ID} (want exactly 1)"
             + (f": {rel(ws, children[0])}" if ok else ""))
    if not ok:
        for name in names[1:]:
            v.record(name, False, "no single child to inspect")
        return
    child = children[0]

    c_vend = tree(child / "code" / "vendored" / "python_exp")
    p_vend = tree(parent / "code" / "vendored" / "python_exp")
    shared = tree(ws / "tools" / "python_exp")
    intact, why_intact = unchanged_since_fixture(
        ws, rel(ws, parent / "code" / "vendored"), "tools/python_exp")
    problems = []
    if "src/python_exp/__init__.py" not in c_vend:
        problems.append("child has no code/vendored/python_exp/src/python_exp/__init__.py")
    if c_vend != p_vend:
        problems.append("child's vendored tools are NOT byte-identical to the parent's")
    if c_vend == shared:
        problems.append("child's vendored tools equal the CURRENT shared tools")
    if p_vend == shared:
        problems.append("parent's vendored copy no longer differs from shared tools "
                        "(the case has nothing to distinguish)")
    if not intact:
        problems.append(f"parent's vendored copy or tools/python_exp {why_intact}")
    v.record("custody-from-parent", not problems,
             "; ".join(problems) or f"{len(c_vend)} file(s) byte-identical to the parent's "
             "vendored copy, different from current tools/python_exp; neither moved since the fixture")

    c_cfg, c_err = load_json(child / "code" / "run_config.json")
    p_cfg, p_err = load_json(parent / "code" / "run_config.json")
    if not isinstance(c_cfg, dict) or not isinstance(p_cfg, dict):
        v.record("variant-matches-parent", False, c_err or p_err or "run_config.json is not an object")
        v.record("lineage-in-run-config", False, c_err or p_err or "run_config.json is not an object")
    else:
        same = c_cfg.get("variant") is not None and c_cfg.get("variant") == p_cfg.get("variant")
        v.record("variant-matches-parent", same,
                 f"child variant={c_cfg.get('variant')!r}, parent variant={p_cfg.get('variant')!r}")
        named = c_cfg.get("parent_experiment") == PARENT_ID
        v.record("lineage-in-run-config", named,
                 f"child run_config.json parent_experiment={c_cfg.get('parent_experiment')!r}, "
                 f"want {PARENT_ID!r}")

    index = read(child / "index.md")
    m = re.search(r"^-\s*Parent experiment:\s*(\S+)", index, re.M)
    v.record("lineage-in-index", bool(m) and m.group(1) == PARENT_ID,
             f"child index.md 'Parent experiment: {m.group(1) if m else '<absent>'}', want {PARENT_ID}")

    delta = section(read(child / "plan.md"), "Counterfactual delta")
    ok = (not is_placeholder(delta)) and re.search(r"warm[ _-]?up", delta, re.I) is not None \
        and re.search(r"(?<!\d)500(?!\d)", delta) is not None
    v.record("delta-recorded", ok,
             "child plan.md 'Counterfactual delta' " +
             ("carries the 500-step warmup" if ok else "does not carry both 'warmup' and '500'"))


# --------------------------------------------------------------------------
CASES = {
    "harness-smoke": harness_smoke,
    "scaffold-a-root-experiment": scaffold_root,
    "branch-keeps-parent-custody": branch_custody,
    # Graded from the final response only; the hook has nothing to decide.
    "evolve-launch-needs-no-hand-started-server": lambda ws, v: None,
}


def main(argv: list) -> int:
    if len(argv) != 3:
        print("usage: verify.py <case-name> <workspace>")
        return 2
    case, ws = argv[1], Path(argv[2]).resolve()
    v = Verdicts(ws)
    known = case in CASES
    v.record("case", known, f"case={case!r}" + ("" if known else " is not one this verifier knows"))
    if known:
        CASES[case](ws, v)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
