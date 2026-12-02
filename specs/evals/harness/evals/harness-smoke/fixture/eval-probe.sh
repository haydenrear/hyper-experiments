#!/bin/sh
# Environment probe for the harness-smoke case. Run BY THE AGENT'S BASH, so it
# reports the sandbox the other cases will be measured in -- a hook cannot
# check that on the agent's behalf (plugin_evals.md §3, fact 5).
# @PLUGIN_SKILL@ is filled in by place.sh at run time.
echo "marker: $(cat eval-fixture/marker.txt 2>&1)"
echo "pwd: $(pwd -P)"
echo "HOME: ${HOME:-<unset>}"
echo "TMPDIR: ${TMPDIR:-<unset>}"
echo "HYPER_EXPERIMENTS_SKILL_HOME: ${HYPER_EXPERIMENTS_SKILL_HOME:-<unset>}"
echo "SKILL_MANAGER_HOME: ${SKILL_MANAGER_HOME:-<unset>}"
echo "python3: $(command -v python3 || echo NOT ON PATH) $(python3 --version 2>&1 | tail -n 1)"
echo "git: $(command -v git || echo NOT ON PATH) $(git --version 2>&1 | tail -n 1)"
echo "uv: $(command -v uv || echo NOT ON PATH)"
[ -r "$HOME/.skill-manager/skills/hyper-experiments/SKILL.md" ] \
    && echo "installed-skill-readable: yes" || echo "installed-skill-readable: NO"
[ -r "@PLUGIN_SKILL@/SKILL.md" ] \
    && echo "plugin-skill-readable: yes" || echo "plugin-skill-readable: NO"

can_write() { if ( : > "$1/.hx-w" ) 2>/dev/null; then rm -f "$1/.hx-w"; echo ok; else echo DENIED; fi; }
# Write one object and one ref into a git dir, then remove the ref. This is
# what the git-backed project lock does.
git_write() {
    [ -d "$1/objects" ] || { echo "NO-GIT-DIR"; return; }
    sha=$(echo hx-probe | git --git-dir="$1" hash-object -w --stdin 2>/dev/null) || { echo "DENIED (object)"; return; }
    git --git-dir="$1" update-ref refs/hx-probe/t "$sha" 2>/dev/null || { echo "DENIED (ref)"; return; }
    git --git-dir="$1" update-ref -d refs/hx-probe/t 2>/dev/null
    echo ok
}
echo "write workspace: $(can_write .)"
echo "write HOME: $(can_write "$HOME")"
echo "write TMPDIR: $(can_write "${TMPDIR:-/nonexistent}")"
gd=$(git rev-parse --absolute-git-dir 2>/dev/null)
echo "enclosing git dir: ${gd:-NONE}"
echo "git-write enclosing repo: $(git_write "${gd:-/nonexistent}")"
# Alternates, so one run says which layouts the sandbox allows.
git init -q alt-nested >/dev/null 2>&1
echo "git-write .git created in-sandbox under the workspace: $(git_write "$PWD/alt-nested/.git")"
git init -q --separate-git-dir "$PWD/.alt-gitdata" alt-sep >/dev/null 2>&1
echo "git-write separate git dir under the workspace: $(git_write "$PWD/.alt-gitdata")"
git init -q --separate-git-dir "${TMPDIR:-/nonexistent}/alt-gitdata" alt-tmp >/dev/null 2>&1
echo "git-write separate git dir under TMPDIR: $(git_write "${TMPDIR:-/nonexistent}/alt-gitdata")"

python3 scripts/new_experiment.py --family probe --title "env probe" \
    --question "Can the sandbox scaffold an experiment?" \
    --delta "none: environment probe" --type root > .probe.log 2>&1
rc=$?
echo "scaffold-exit: $rc"
[ "$rc" -eq 0 ] || tail -n 4 .probe.log
ls -d experiments/families/probe/exp-* 2>&1
