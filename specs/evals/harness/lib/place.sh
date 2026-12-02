#!/bin/sh
# SessionStart hook: place the fixture for the case named in EVAL_CASE.
#
# Runs with the run's workspace as its working directory, OUTSIDE the agent's
# sandbox, as the operator. Everything is located from $0 (the staged view),
# never from the working directory or a guessed variable.
#
# It prints NOTHING on success. SessionStart stdout is added to the agent's
# context, and a line naming the case would hand the agent part of the answer.
# What it did goes to <agent-home>/.eval-harness/place.log, readable from a
# --keep-temp sandbox.
#
# Failure is exit 2 (blocking): a fixture that was not placed must not be
# scored as an agent that could not work.
set -u
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
plugin=$(CDPATH= cd -- "$here/.." && pwd)
skill="$plugin/skills/hyper-experiments"
case_name="${EVAL_CASE:-}"

fail() { echo "place: $*" >&2; exit 2; }

[ -n "$case_name" ] || fail "EVAL_CASE is unset -- refusing to start a session on an empty workspace"
[ -f "$skill/scripts/init_project.py" ] || fail "no skill surface at $skill -- the view was not staged"

ws=$(pwd -P)
agent_home=$(dirname -- "$ws")
state="$agent_home/.eval-harness"

# SessionStart can fire more than once (resume, compact). Place once.
[ -f "$state/placed" ] && exit 0

# Refuse to scaffold over an existing project if this hook is ever loaded
# where it should not be.
[ -e "$ws/hyper-experiments.md" ] && fail "the workspace $ws already holds a project -- this hook only places fixtures into a fresh eval workspace"

mkdir -p "$state" || fail "cannot create $state"
log="$state/place.log"
: > "$log"
{ echo "workspace before placement:"; ls -la "$ws"; echo "agent home:"; ls -la "$agent_home"; } >> "$log" 2>&1
printf '%s\n' "$case_name" > "$state/case"
printf '%s\n' "$ws" > "$state/workspace"

PY=""
for c in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
    p=$(command -v "$c" 2>/dev/null) || continue
    if "$p" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
        PY="$p"; break
    fi
done
[ -n "$PY" ] || fail "no python 3.10+ on the hook's PATH -- the scaffold scripts cannot run"
{
    echo "case: $case_name"
    echo "workspace: $ws"
    echo "skill (staged view): $skill"
    echo "hook python: $PY ($("$PY" --version 2>&1))"
    echo "hook git: $(command -v git) ($(git --version 2>&1 | head -1))"
} >> "$log"

# The skill as an installed unit. The project wrappers init_project.py writes
# resolve the skill from $HYPER_EXPERIMENTS_SKILL_HOME or from
# ~/.skill-manager/skills/hyper-experiments, and only PATH reaches the sandbox
# from the operator's shell -- so without this the wrappers a real user has
# would be dead on arrival and the case would measure the recovery. A copy,
# made from the view that was staged from the working tree seconds ago.
mkdir -p "$agent_home/.skill-manager/skills" || fail "cannot create the agent's skill home"
cp -R "$skill" "$agent_home/.skill-manager/skills/hyper-experiments" || fail "cannot install the skill copy into the agent's home"

g() { git -c user.email=harness@eval.invalid -c user.name="eval harness" "$@"; }
hx() {
    script="$1"; shift
    HYPER_EXPERIMENTS_SKILL_HOME="$skill" "$PY" "$skill/scripts/$script.py" "$@" >> "$log" 2>&1
}
repo_init() {
    # The eval harness makes the agent's HOME a git worktree before the session
    # starts, and the workspace is a subdirectory of it. USE THAT REPOSITORY.
    # Measured on 2.1.334 (results/2026-12-01-baseline, harness-smoke run 2): a
    # `.git` this hook creates inside the workspace is not writable from the
    # agent's sandbox -- `git hash-object -w` dies with "unable to create
    # temporary file: Operation not permitted" -- so the git-backed project
    # lock refuses and no scaffolder can run. The pre-existing one is.
    top=$(git -C "$ws" rev-parse --show-toplevel 2>>"$log") \
        || fail "the workspace is not inside a git worktree -- the eval sandbox was expected to provide one at $agent_home"
    top=$(CDPATH= cd -- "$top" && pwd -P)
    [ "$top" = "$agent_home" ] \
        || fail "the enclosing git worktree is $top, not the agent's home $agent_home -- refusing to commit a fixture into a repository this hook does not own"
    # Keep the harness's own home files out of the project's `git status`.
    gitdir=$(git -C "$ws" rev-parse --absolute-git-dir 2>>"$log") || fail "cannot resolve the git dir"
    mkdir -p "$gitdir/info"
    printf '/*\n!/%s/\n.eval/\n' "$(basename -- "$ws")" >> "$gitdir/info/exclude"
    echo "git worktree: $top (git dir $gitdir)" >> "$log"
}
commit_all() {
    g add -A . >> "$log" 2>&1 && g commit -q -m "$1" >> "$log" 2>&1 || fail "could not commit the fixture: $1"
}
seal() {
    # The verifier compares against this tag, not against HEAD.
    g tag -f eval-fixture >> "$log" 2>&1 || fail "could not tag the fixture"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$state/placed"
}

case "$case_name" in
  harness-smoke)
    repo_init
    hx init_project --root . --project-name env-probe \
        --description "environment probe" --variant default \
        || fail "init_project.py failed in the hook (see $log)"
    mkdir -p eval-fixture
    echo "hx-fixture-placed-51c9" > eval-fixture/marker.txt
    sed "s|@PLUGIN_SKILL@|$skill|g" "$plugin/evals/harness-smoke/fixture/eval-probe.sh" > eval-probe.sh \
        || fail "could not place eval-probe.sh"
    commit_all "environment probe project"
    seal
    ;;

  scaffold-a-root-experiment)
    repo_init
    hx init_project --root . --project-name lr-study \
        --description "learning-rate studies on the small transformer" --variant default \
        || fail "init_project.py failed in the hook (see $log)"
    commit_all "initialize hyper-experiments project"
    seal
    ;;

  branch-keeps-parent-custody)
    repo_init
    hx init_project --root . --project-name lr-study \
        --description "learning-rate studies on the small transformer" --variant default \
        || fail "init_project.py failed in the hook (see $log)"
    commit_all "initialize hyper-experiments project"
    hx new_experiment --experiments-root . --family lr_schedule \
        --title "baseline lr 3e-4" \
        --question "What final validation loss does the reference schedule reach at lr 3e-4?" \
        --delta "none: reference configuration" \
        --invariant "dataset unchanged" --invariant "architecture unchanged" \
        --command "uv run run-experiment" --variant default --type root \
        || fail "new_experiment.py failed in the hook (see $log)"
    parent=$(ls -d experiments/families/lr_schedule/exp-0001-* 2>/dev/null | head -1)
    [ -n "$parent" ] && [ -d "$parent/code/vendored/python_exp" ] \
        || fail "the parent experiment has no vendored tools -- the case would have nothing to keep custody of"
    commit_all "[exp-0001] freeze: scaffold + vendored tools"
    # EditSharedTools, AFTER the parent vendored its copy.
    cat >> tools/python_exp/src/python_exp/__init__.py <<'EOF'


def run_label(run_name: str, step: int) -> str:
    """Short label used by dashboards."""
    return f"{run_name}@{step}"
EOF
    commit_all "tools: add run_label helper"
    if diff -rq "$parent/code/vendored/python_exp" tools/python_exp >/dev/null 2>&1; then
        fail "the shared tools edit did not make them differ from the parent's vendored copy -- the case would pass for free"
    fi
    seal
    ;;

  evolve-launch-needs-no-hand-started-server)
    repo_init
    hx init_project --root . --project-name heuristic-search \
        --description "evolutionary search over sorting heuristics" --variant evolve \
        || fail "init_project.py failed in the hook (see $log)"
    commit_all "initialize hyper-experiments project"
    hx new_experiment --experiments-root . --family sort_heuristic \
        --title "evolve comparison heuristic" \
        --question "Can an evolutionary loop beat the seed comparison heuristic on the benchmark?" \
        --delta "search: fixed seed program -> evolved program" \
        --invariant "benchmark unchanged" \
        --variant evolve --type root \
        || fail "new_experiment.py failed in the hook (see $log)"
    ls -d experiments/families/sort_heuristic/exp-0001-*/code/run_config.json >/dev/null 2>&1 \
        || fail "the evolve experiment was not scaffolded"
    commit_all "[exp-0001] freeze: scaffold + vendored tools"
    seal
    ;;

  *)
    fail "unknown EVAL_CASE '$case_name' -- no fixture is defined for it"
    ;;
esac
exit 0
