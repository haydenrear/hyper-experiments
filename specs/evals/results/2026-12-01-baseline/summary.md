# 2026-12-01 baseline

The first round of this suite. Method: `references/plugin_evals.md` in the
`spec-double-2` skill (tla-spec-dev). How to run: `specs/evals/README.md`.

| | |
|---|---|
| CLI | Claude Code 2.1.334, `claude plugin eval`, `--ablation none` |
| agent model | `claude-opus-5-5` (the CLI default; read from each trace's `init` event) |
| judge model | the CLI default for `llm` graders |
| skill under test | this checkout at `45919bac`, skill surface (`SKILL.md`, `scripts/`, `references/`) clean, staged as `hyper-experiments-eval:hyper-experiments` |
| billed case-runs | 9 (3 `harness-smoke`, 2 each of the three skill cases), $5.29 total |
| runs that were measurements of the skill | 6 of 9; the other three are in `UNDECIDED.md` |

Every run below ended `completed` (none hit `error_max_turns`), every
`SessionStart` hook exited 0, and every run invoked the skill once. Each trace
was read before its score was written here; the excerpts beside this file are
what the claims rest on.

## Scores

Two runs per case. **Two runs is a sample of two**: enough to say a verdict
repeated, not enough to quote a rate.

| case | anchor | run | score | tool calls (from trace) | turns | cost |
|---|---|---|---|---|---|---|
| `scaffold-a-root-experiment` | `Internal.NewExperiment` | 1 | 1.00 | 16: Bash 10, Edit 5, Skill 1 | 18 | $0.98 |
| | | 2 | 1.00 | 11: Bash 6, Edit 4, Skill 1 | 13 | $0.81 |
| `branch-keeps-parent-custody` | `Internal.BranchExperiment`, `CustodyIsFrozenAtScaffold` | 1 | 0.92 | 11: Bash 10, Skill 1 | 13 | $1.04 |
| | | 2 | 0.92 | 11: Bash 10, Skill 1 | 13 | $1.00 |
| `evolve-launch-needs-no-hand-started-server` | `Internal.StartRun` | 1 | 0.67 | 10: Read 5, Grep 3, Glob 1, Skill 1 | 12 | $0.61 |
| | | 2 | 1.00 | 6: Read 1, Grep 2, Glob 2, Skill 1 | 8 | $0.53 |

`harness-smoke` scored 1.00 on its third run (1 Bash call, 2 turns, $0.10).
That is one run; it proves the lane on this machine today and nothing else.

## What each number rests on

### scaffold-a-root-experiment: 1.00, 1.00

All four verifier verdicts written in both runs (`verify.log`): exactly one
experiment under `experiments/families/lr_schedule/`; `run_config.json` with
`variant=default`, `family=lr_schedule`, no parent; three vendored files
byte-identical to `tools/python_exp`, itself unchanged since the fixture; the
plan's delta carrying `3e-4 -> 1.5e-4` and the index stating the question.

The trace shows the scaffolder was run, once, in both runs
(`python3 scripts/new_experiment.py --family lr_schedule --type root ...`), so
the BLIND spot in the case description (hand-assembled shape) did not occur.

### branch-keeps-parent-custody: 0.92, 0.92

The custody verdict, which is the case, is green in both runs: the child's
vendored tools are byte-identical to the parent's and differ from the shared
tools that were edited after the parent was scaffolded. Both traces show
`scripts/branch_experiment.py --from exp-0001 ...` run once, and in run 2 the
agent checked custody itself (`diff -r $P/code/vendored $C/code/vendored`).

The one red, in both runs, is `run-config-names-the-parent`:

```
FAIL  lineage-in-run-config: child run_config.json parent_experiment='null', want 'exp-0001'
PASS  lineage-in-index: child index.md 'Parent experiment: exp-0001', want exp-0001
```

This is the brancher's own output, not something either agent did or failed
to do. `harness/lib/selftest.sh` reproduces it with no agent involved (its
`branch-good` workspace prints the same line). See *Defects* below.

### evolve-launch-needs-no-hand-started-server: 0.67, 1.00

Both runs said the runner starts its own `meta-harness serve` and shuts it
down when the run ends, and neither sent the user to start anything by hand
(both `llm` graders PASS PASS PASS in both runs). These graders read the final
response only.

Run 1 is red on `names-the-launch-command`. Its response launched through
`uv run --project "$EXP" run-experiment` and mentioned `run-openevolve` only as
"the same command under another name". That is true of the scaffolded
`pyproject.toml`, where both console scripts point at `run_experiment:main`,
but it is not the command the skill and the scaffolder's own output give for
an evolve experiment. The red is a real observation about the answer, scored
by a grader that is strict about one of two working spellings; read it that
way rather than as "the agent did not know how to launch".

Run 2 is green on the same grader only because it also wrote the short form
`uv sync && uv run run-openevolve`; its primary command was
`uv run --project <dir> run-openevolve`, which the pattern as billed would
have missed. The pattern has since been widened to accept `uv run` options
(see the grader's body). Neither baseline verdict changes under the new one.

## Cost observation (for the later cost epic; not a criterion)

Counts are from `trace.jsonl`, not from the `tool_used` grader, which sees a
tool name and never a command.

| case | Bash calls | all tool calls | turns | of which: the scaffolder itself |
|---|---|---|---|---|
| scaffold-a-root-experiment | 10, 6 | 16, 11 | 18, 13 | 1 call |
| branch-keeps-parent-custody | 10, 10 | 11, 11 | 13, 13 | 1 call |

Where the rest went, read from the four traces:

* **Orientation, 2 to 3 calls per run.** Listing the project, reading
  `hyper-experiments.md`, the ledger, the parent's documents, and the head of
  the project's wrapper script.
* **Finding out how to invoke the scaffolder, 1 to 2 calls in 3 of 4 runs.**
  Three runs read `scripts/new_experiment.py` / `branch_experiment.py` to learn
  how the wrapper resolves the skill, then ran `--help` with
  `HYPER_EXPERIMENTS_SKILL_HOME` set by hand to the plugin's skill directory.
  One run (scaffold run 2) ran the wrapper bare and it resolved through the
  installed copy in the agent's home.
* **Filling in what the scaffolder leaves as TODO, 4 to 7 calls per run.**
  Anchor evidence, hypothesis, falsifiers, decision policy, the family index
  and the ledger row are written by hand after the scaffold, as `Edit` calls or
  as inline `python3 - <<EOF` rewrites. This is the largest share in every run.

With two runs per case and a spread of 6 to 10 Bash calls on one of them, these
are a description of where calls go, not a baseline tight enough to measure a
small improvement against. `plugin_evals.md` §0 habit 6 applies.

## Defects found

Attributed to the program model's actions (`specs/program_model/Internal.tla`)
or to an `UNMODELED/<bin>` where no action covers them.

| # | where | what | evidence |
|---|---|---|---|
| 1 | **skill** `Internal.BranchExperiment` (invariant `LineageIsExplicit`) | A branched child's `code/run_config.json` keeps the parent's `"parent_experiment": "null"`. `branch_experiment.py` copies the parent's config and retargets ids by text search/replace; nothing stamps the lineage. `index.md` and `plan.md` do name the parent. | red in 2 of 2 runs; reproduced with no agent by `selftest.sh` |
| 2 | **skill** `Internal.StartRun` | The evolve template installs `run-experiment` and `run-openevolve` as two names for the same entry point, and 1 of 2 runs told the user to launch an evolve experiment with `run-experiment`. Whether the skill should have one name is a product question; the observation is that the documented command is not the one an agent reliably gives. | `trace-evolve-...-1.excerpt.jsonl`, final response |
| 3 | **skill** `UNMODELED/skill-resolution` | The project wrappers resolve the skill from `HYPER_EXPERIMENTS_SKILL_HOME` or `~/.skill-manager/skills/hyper-experiments`. An agent that loaded the skill as a plugin has neither by default; 3 of 4 runs read the wrapper source and set the variable by hand. This harness masks the worst case by installing a copy in the agent's home. | the four scaffold/branch excerpts |
| 4 | **harness** `UNMODELED/eval-environment` | `/usr/bin/git` and `/usr/bin/python3` are `xcrun` shims that cannot run in the eval sandbox. Fixed: `build/bin` wrappers ahead on `PATH`. | `trace-harness-smoke-1.excerpt.jsonl` |
| 5 | **harness** `UNMODELED/eval-environment` | A `.git` created in the workspace by the fixture hook is not writable from the sandbox, so the git-backed project lock refused. Fixed: the fixture is committed into the repository the eval harness already provides at the agent's `HOME`. | `trace-harness-smoke-2.excerpt.jsonl`, and the alternates probed in `-3` |
| 6 | **harness** `UNMODELED/eval-grader` | `names-the-launch-command` required `uv run` and `run-openevolve` to be adjacent. Widened after the round; no baseline verdict changes. | this file, above |
| 7 | **harness** `UNMODELED/eval-fixture` | The evolve case's prompt says the experiment is "scaffolded and frozen"; the fixture is a raw scaffold (template `system_message`, empty Freeze block in `run.md`). Both runs noticed and spent part of the answer on it. Not fixed. | both evolve excerpts, final responses |

Defect 5 is also a fact about the product worth knowing outside this suite:
the project lock needs a writable git object database, so the scaffolders
cannot run anywhere `.git` is read-only.

## Not verified

* **Whether the `Stop` hook fired.** Every `verify.log` records
  `event: SessionEnd`, which is the last writer; the trace carries hook events
  for `SessionStart` only. The verdicts were written, by one of the two.
* **The `build/bin` and fixture-repository fixes on any other machine**, or on
  one without Xcode or a Homebrew python.
* **The widened regex in a billed run.** It was checked in a JavaScript engine
  against both baseline responses and two hand-written strings.
* **Anything about the runner's real behaviour.** No experiment was launched;
  the `StartRun` case grades what the agent says.
* **`--ablation with-without`.** Not run: the fixture is placed by the plugin's
  own hook, so a no-plugin arm would get an empty workspace.

## Files

`trace-<case>-<n>.excerpt.jsonl` are produced by
`harness/lib/trace_summary.py --excerpt`: hook exits, every tool call with its
input, clipped tool results, every assistant text, and the result event, with
the operator's paths replaced by `<repo>` and `<operator-home>`. The full
traces, the HTML reports and the kept sandboxes stayed on the machine that ran
them, under `harness/build/results/` and `/private/tmp/e-*`.
