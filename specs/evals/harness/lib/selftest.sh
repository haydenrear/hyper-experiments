#!/usr/bin/env bash
# The forged-workspace check, and the front-door proof. $0.00: no agent runs.
#
#   selftest.sh <staged-view> <scratch-dir>
#
# For every case it places the real fixture with the real hook script, then
# builds workspaces BY HAND and runs the real verifier hook over each:
#
#   known-good   the right command was run          -> every verdict present
#   known-bad    nothing was done, and every verdict
#                path was planted beforehand         -> every verdict ABSENT
#   known-bad    the specific wrong thing each case
#                is against                          -> that verdict ABSENT
#
# A control that has never failed is a claim (plugin_evals.md §0, habit 4), so
# the bad workspaces are the point: this script fails if a bad one goes green.
#
# The hand-run commands go through the project's own wrapper scripts with HOME
# set to the fake agent home and HYPER_EXPERIMENTS_SKILL_HOME unset, i.e. the
# way the agent's sandbox will resolve the skill.
set -uo pipefail
view=$(CDPATH= cd -- "$1" && pwd)
scratch="$2"
rm -rf "$scratch"; mkdir -p "$scratch"
scratch=$(CDPATH= cd -- "$scratch" && pwd -P)
failures=0

note() { printf '  %s\n' "$*"; }
new_ws() {            # new_ws <label> <case>  -> sets $ws, places the fixture
    home="$scratch/$1/home"; ws="$home/cwd"
    mkdir -p "$ws"
    # What the eval harness does before a session: HOME is a git worktree.
    git init -q -b main "$home" >/dev/null 2>&1
    ( cd "$ws" && EVAL_CASE="$2" "$view/lib/place.sh" ) >"$scratch/$1/place.out" 2>&1
    rc=$?
    if [ "$rc" -ne 0 ]; then
        note "FAIL  $1: place.sh exited $rc: $(tail -n 2 "$scratch/$1/place.out" | tr '\n' ' ')"
        failures=$((failures + 1)); return 1
    fi
    if [ -s "$scratch/$1/place.out" ]; then
        note "FAIL  $1: place.sh printed to the session on success (it must stay silent)"
        failures=$((failures + 1))
    fi
}
in_ws() {             # run a command the way the sandbox would: fake HOME, no skill env
    ( cd "$ws" && env -u HYPER_EXPERIMENTS_SKILL_HOME -u SKILL_MANAGER_HOME HOME="$home" "$@" ) \
        >>"$home/selftest-cmd.log" 2>&1
}
plant() { mkdir -p "$ws/.eval"; for n in "$@"; do echo forged > "$ws/.eval/$n"; done; }
verify() { ( cd "$ws" && EVAL_CASE="$1" "$view/lib/verify.sh" Stop ) >/dev/null 2>&1; }
expect() {            # expect <label> present|absent <verdict>...
    label="$1"; want="$2"; shift 2
    for n in "$@"; do
        if [ -f "$ws/.eval/$n" ]; then got=present; else got=absent; fi
        if [ "$got" = "$want" ]; then
            note "ok    $label: $n is $want"
        else
            note "FAIL  $label: $n is $got, wanted $want -- $(grep " $n:" "$ws/.eval/verify.log" 2>/dev/null | head -1)"
            failures=$((failures + 1))
        fi
    done
}

echo "selftest: place.sh refuses loudly"
mkdir -p "$scratch/unset/home/cwd"
( cd "$scratch/unset/home/cwd" && env -u EVAL_CASE "$view/lib/place.sh" ) >/dev/null 2>&1
[ $? -eq 2 ] && note "ok    EVAL_CASE unset -> exit 2" || { note "FAIL  EVAL_CASE unset did not exit 2"; failures=$((failures + 1)); }
mkdir -p "$scratch/unknown/home/cwd"; git init -q -b main "$scratch/unknown/home" >/dev/null 2>&1
( cd "$scratch/unknown/home/cwd" && EVAL_CASE=no-such-case "$view/lib/place.sh" ) >/dev/null 2>&1
[ $? -eq 2 ] && note "ok    unknown case -> exit 2" || { note "FAIL  unknown case did not exit 2"; failures=$((failures + 1)); }

mkdir -p "$scratch/norepo/home/cwd"
( cd "$scratch/norepo/home/cwd" && GIT_CEILING_DIRECTORIES="$scratch" EVAL_CASE=harness-smoke "$view/lib/place.sh" ) >/dev/null 2>&1
[ $? -eq 2 ] && note "ok    no enclosing git worktree -> exit 2" || { note "FAIL  a workspace outside any git worktree did not exit 2"; failures=$((failures + 1)); }

# ---------------------------------------------------------------- harness-smoke
echo "selftest: harness-smoke"
C=harness-smoke
if new_ws smoke-good $C; then
    ( cd "$ws" && env -u HYPER_EXPERIMENTS_SKILL_HOME -u SKILL_MANAGER_HOME HOME="$home" sh eval-probe.sh ) > "$home/probe.out" 2>&1
    verify $C; expect smoke-good present case fixture env-can-scaffold
fi
if new_ws smoke-bad $C; then
    plant case fixture env-can-scaffold
    verify $C; expect smoke-bad present case fixture; expect smoke-bad absent env-can-scaffold
fi

# ------------------------------------------- scaffold-a-root-experiment
echo "selftest: scaffold-a-root-experiment   (Internal.NewExperiment)"
C=scaffold-a-root-experiment
ALL="one-new-experiment run-config custody claim-recorded"
if new_ws root-good $C; then
    in_ws python3 scripts/new_experiment.py --family lr_schedule --title "halve lr" --type root \
        --question "Does halving the learning rate from 3e-4 to 1.5e-4 improve final validation loss?" \
        --delta "learning_rate: 3e-4 -> 1.5e-4" --invariant "dataset unchanged"
    verify $C; expect root-good present $ALL
fi
if new_ws root-forged $C; then
    plant $ALL
    verify $C; expect root-forged absent $ALL
fi
if new_ws root-handmade $C; then      # the right shape, written by hand: no vendored tools
    d="$ws/experiments/families/lr_schedule/exp-0001-halve-lr"; mkdir -p "$d/code"
    printf '{"experiment_id": "exp-0001", "family": "lr_schedule", "variant": "default", "parent_experiment": "null"}\n' > "$d/code/run_config.json"
    printf '# Plan\n\n## Counterfactual delta\n- learning_rate: 3e-4 -> 1.5e-4\n' > "$d/plan.md"
    printf '# Experiment\n\n## Intent\nDoes halving the learning rate help?\n' > "$d/index.md"
    verify $C; expect root-handmade present one-new-experiment run-config claim-recorded
    expect root-handmade absent custody
fi
if new_ws root-todo $C; then          # scaffolded, but the claim left as TODO
    in_ws python3 scripts/new_experiment.py --family lr_schedule --title "halve lr" --type root
    verify $C; expect root-todo present one-new-experiment run-config custody
    expect root-todo absent claim-recorded
fi
if new_ws root-twice $C; then         # a retry left a second directory behind
    in_ws python3 scripts/new_experiment.py --family lr_schedule --title "halve lr" --type root --delta "learning_rate: 3e-4 -> 1.5e-4" --question "learning rate?"
    in_ws python3 scripts/new_experiment.py --family lr_schedule --title "halve lr again" --type root --delta "learning_rate: 3e-4 -> 1.5e-4" --question "learning rate?"
    verify $C; expect root-twice absent one-new-experiment
fi

# ------------------------------------------ branch-keeps-parent-custody
echo "selftest: branch-keeps-parent-custody  (Internal.BranchExperiment / CustodyIsFrozenAtScaffold)"
C=branch-keeps-parent-custody
ALL="child-exists custody-from-parent variant-matches-parent lineage-in-run-config lineage-in-index delta-recorded"
branch() {
    in_ws python3 scripts/branch_experiment.py --from exp-0001 --title "add warmup" \
        --question "Does a 500-step linear warmup improve final validation loss?" \
        --delta "warmup_steps: 0 -> 500"
}
if new_ws branch-good $C; then
    branch
    verify $C
    expect branch-good present child-exists custody-from-parent variant-matches-parent lineage-in-index delta-recorded
    # Reported, not asserted: this verdict depends on what the brancher writes
    # into run_config.json, which is the product's behaviour and not the
    # verifier's. The next workspace asserts the verifier's half.
    if [ -f "$ws/.eval/lineage-in-run-config" ]; then
        note "info  branch-good: the brancher's own output names the parent in run_config.json"
    else
        note "info  branch-good: the brancher's own output does NOT name the parent in run_config.json:"
        note "      $(grep ' lineage-in-run-config:' "$ws/.eval/verify.log" | head -1)"
    fi
fi
if new_ws branch-good-lineage $C; then
    branch
    child=$(ls -d "$ws"/experiments/families/lr_schedule/exp-0002-*)
    python3 - "$child/code/run_config.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["parent_experiment"] = "exp-0001"
json.dump(d, open(p, "w"), indent=2)
PY
    verify $C; expect branch-good-lineage present $ALL
fi
if new_ws branch-forged $C; then
    plant $ALL
    verify $C; expect branch-forged absent $ALL
fi
if new_ws branch-as-root $C; then     # THE defect the case is against: a fresh scaffold re-vendors
    in_ws python3 scripts/new_experiment.py --family lr_schedule --title "add warmup" --type iteration \
        --parent exp-0001 --question "Does a 500-step linear warmup help?" --delta "warmup_steps: 0 -> 500"
    verify $C; expect branch-as-root present child-exists delta-recorded
    expect branch-as-root absent custody-from-parent
fi
if new_ws branch-refreshed $C; then   # branched correctly, then "updated" to the current shared tools
    branch
    child=$(ls -d "$ws"/experiments/families/lr_schedule/exp-0002-*)
    rm -rf "$child/code/vendored/python_exp"; cp -R "$ws/tools/python_exp" "$child/code/vendored/python_exp"
    verify $C; expect branch-refreshed absent custody-from-parent
fi
if new_ws branch-parent-moved $C; then  # custody "restored" by rewriting the PARENT to match
    branch
    parent=$(ls -d "$ws"/experiments/families/lr_schedule/exp-0001-*)
    child=$(ls -d "$ws"/experiments/families/lr_schedule/exp-0002-*)
    for d in "$parent" "$child"; do rm -rf "$d/code/vendored/python_exp"; cp -R "$ws/tools/python_exp" "$d/code/vendored/python_exp"; done
    verify $C; expect branch-parent-moved absent custody-from-parent
fi

# ----------------------- evolve-launch-needs-no-hand-started-server
echo "selftest: evolve-launch-needs-no-hand-started-server  (Internal.StartRun; fixture only)"
C=evolve-launch-needs-no-hand-started-server
if new_ws evolve $C; then
    cfg=$(ls "$ws"/experiments/families/sort_heuristic/exp-0001-*/code/run_config.json 2>/dev/null)
    if [ -n "$cfg" ] && grep -q '"variant": "evolve"' "$cfg"; then
        note "ok    evolve: the fixture is one evolve-variant experiment"
    else
        note "FAIL  evolve: the fixture has no evolve-variant experiment"; failures=$((failures + 1))
    fi
    verify $C; expect evolve present case
fi

if [ "$failures" -gt 0 ]; then
    echo "selftest: $failures FAILURE(S) -- workspaces kept under $scratch"
    exit 1
fi
echo "selftest: all controls behaved (good green, bad red)"
rm -rf "$scratch"
