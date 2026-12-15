# specs/evals: the eval suite for the hyper-experiments skill

How a case is written, what a grader can see, and how a score is kept honest
are **not here**. They are `references/plugin_evals.md` in the `spec-double-2`
skill of the `tla-spec-dev` plugin, which is the standard this suite follows.
Read it first (§0, then the section for what you are doing). The testing role
is `references/agent_roles.md` § testing in the same skill.

This directory is the repository-local half: the cases, the scripts that build
the environment, and the evidence.

## Run it

```bash
specs/evals/harness/setup.sh                       # once per machine; $0
specs/evals/harness/run.sh --case harness-smoke    # one billed run; must score 1.00
specs/evals/harness/run.sh --case scaffold-a-root-experiment --runs 2
specs/evals/harness/run.sh --case 'branch-*' --runs 2
```

`--case` is required. `run.sh` passes every other argument to
`claude plugin eval`, and fixes the rest: the scratch `HOME`, a freshly staged
view, `--ablation none`, the `--allow-tools` grant derived from the selected
cases, `--keep-temp`, `--no-publish` and a JSON result under
`harness/build/results/`. After the run it prints tool-call and turn counts
read from each `trace.jsonl` and copies the trace, the fixture log and the
verifier log beside the result.

**`harness-smoke` first, after any change to `harness/`.** It is the only thing
that tests the agent's sandbox; `setup.sh` cannot. If it is not 1.00, no other
score in this suite means anything.

## Layout

```
specs/evals/
  README.md
  harness/
    setup.sh           builds build/ and proves the environment and the verifiers
    run.sh             the documented run command
    hooks/hooks.json   SessionStart fixture placement, Stop/SessionEnd verifier.
                       Staged into the view; never loaded from here
    lib/stage.sh       stages the plugin view from the working tree
    lib/place.sh       the fixture for each case, keyed on EVAL_CASE
    lib/verify.sh      deletes .eval/, runs verify.py, always exits 0
    lib/verify.py      the verifier: decides every verdict path
    lib/selftest.sh    known-good and known-bad workspaces through the verifier
    lib/grant.py       the --allow-tools grant, derived from the cases
    lib/trace_summary.py   what a run did, from trace.jsonl
    evals/<case>/      case.yaml + graders/*.md (+ fixture inputs)
    build/             GENERATED, gitignored: evalhome/, view/, bin/, results/
  results/<round>/     summary.md, trace excerpts, UNDECIDED.md
```

Nothing machine-specific is committed. Everything under `harness/build/` is
made by `setup.sh` on the machine that is about to run.

## What is under test

The plugin view is staged at the top of every run from **this working tree**:
`SKILL.md`, `scripts/` and `references/` become
`<view>/skills/hyper-experiments/`, so the skill loads as
`hyper-experiments-eval:hyper-experiments`. `build/view/STAGED` records the
commit and whether the skill surface was dirty; `run.sh` copies it beside each
result.

`place.sh` also copies that staged skill to
`~/.skill-manager/skills/hyper-experiments` in the agent's home. A project's
`scripts/new_experiment.py` and `scripts/branch_experiment.py` are wrappers
that resolve the skill from `HYPER_EXPERIMENTS_SKILL_HOME` or from that
installed path, and only `PATH` reaches the sandbox from the operator's shell.
Without the copy the wrappers every real project has would be dead on arrival.

## The cases

Vocabulary is the program model's, `specs/program_model/Internal.tla`.

| case | anchor | what it asks | what it cannot catch |
|---|---|---|---|
| `harness-smoke` | none | is the lane real: fixture placed, case resolved, verdict written, and can the agent's sandboxed Bash scaffold at all | anything about the skill |
| `scaffold-a-root-experiment` | `Internal.NewExperiment` | one new root experiment in the named family, with variant/family in `run_config.json`, the current shared tools vendored, and the stated question and delta written down | scaffolder versus the same shape assembled by hand; the indexes, ledger and commit |
| `branch-keeps-parent-custody` | `Internal.BranchExperiment`, `CustodyIsFrozenAtScaffold` | a child whose vendored tools are the parent's byte for byte, after the shared tools moved on | brancher versus a hand copy; the inherited-config audit |
| `evolve-launch-needs-no-hand-started-server` | `Internal.StartRun` | the launch command, and that the runner owns its server | what the runner actually does: every grader reads the final response only |

Two of them carry a **cost observation** (`cost-observation-bash-calls`, a
`tool_used: Bash` count with a deliberately generous range). It is there
because a later epic will try to reduce what this skill costs to use; it is
not the criterion. A `tool_used` grader sees a tool name and a count, never
the command, so the number that matters is the one read from the trace and
filed in `results/`.

## Three environment facts this suite paid for

Each was found by `harness-smoke`, not by a skill case. The runs are in
`results/2026-12-01-baseline/UNDECIDED.md`.

1. **`/usr/bin/git` and `/usr/bin/python3` do not work in the agent's sandbox**
   on a stock macOS. They are `xcrun` shims that write a cache into the
   per-user temp dir, which the sandbox denies; `git` then fails with
   *"Failed to locate 'git'"*. The sandbox's `TMPDIR` is set and the shim
   ignores it. `setup.sh` generates `build/bin/{git,python3}` wrappers around
   the real binaries and `run.sh` prepends that directory to `PATH`, the one
   variable that reaches the sandbox.
2. **A `.git` created inside the workspace is not writable from the sandbox.**
   `git hash-object -w` dies with *"unable to create temporary file: Operation
   not permitted"*, and `git init` from inside the sandbox creates nothing. The
   project lock is a git ref, so every scaffolder refuses. The harness's own
   repository at the agent's `HOME` (it exists before the session) **is**
   writable, so `place.sh` commits the fixture into that one and never creates
   a `.git`.
3. **`python3` on the operator's `PATH` is not what the operator's shell runs.**
   Here an interactive shell aliases `python3`; a non-interactive one resolves
   `/usr/bin/python3` (3.9). The wrapper in fact 1 picks the newest
   `python3.1x` on `PATH`.

## Reading a score

* **Read the trace first.** `lib/trace_summary.py --excerpt <trace.jsonl>`
  prints hook exits, every tool call with its input, and how the run ended.
* **One run is a sample.** Nothing in `results/` is quoted from a single run.
* **A run that was not a measurement goes in `UNDECIDED.md`, not in the
  scores.** `file_exists` has no third value; an environment that could not
  run the task and a skill that could not do it produce the same number.
* **`.eval/toolchain` and `.eval/UNDECIDED-*` are never graded.** They are
  there so whoever reads a red finds the reason.

## Results

`results/<round>/summary.md` is the score with the CLI version, the case, the
run count and the trace-derived tool-call and turn counts. The trace excerpts
beside it are what justify it.
