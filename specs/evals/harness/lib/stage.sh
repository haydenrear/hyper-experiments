#!/usr/bin/env bash
# Stage the thin plugin view under harness/build/view. Sourced by setup.sh and
# run.sh; never run in a session.
#
# The view is a COPY made from the working tree at the top of every run, so it
# carries whatever this checkout carries and cannot drift (plugin_evals.md §3,
# "a view staged at run time"). It holds the skill surface and nothing else of
# the repository: the checkout is far over the 20,000-entry limit once the
# gitignored project home is counted.
#
# The hooks are staged here and are committed nowhere a session loads them
# from: this repository is an installable skill, and a hooks.json at its root
# would fire in every user's session.

stage_view() {
    local harness="$1" repo="$2" view="$3"
    local f
    for f in SKILL.md scripts references; do
        [ -e "$repo/$f" ] || { echo "stage: $repo/$f is missing -- not a hyper-experiments checkout" >&2; return 1; }
    done
    rm -rf "$view"
    mkdir -p "$view/.claude-plugin" "$view/skills/hyper-experiments" "$view/hooks"
    printf '%s\n' '{"name": "hyper-experiments-eval", "version": "0.1.0", "experimental": {"evals": "evals"}}' \
        > "$view/.claude-plugin/plugin.json"
    cp "$repo/SKILL.md" "$view/skills/hyper-experiments/SKILL.md"
    cp -R "$repo/scripts" "$view/skills/hyper-experiments/scripts"
    cp -R "$repo/references" "$view/skills/hyper-experiments/references"
    find "$view/skills" -name __pycache__ -type d -prune -exec rm -rf {} +
    cp "$harness/hooks/hooks.json" "$view/hooks/hooks.json"
    cp -R "$harness/lib" "$view/lib"
    cp -R "$harness/evals" "$view/evals"
    chmod +x "$view/lib/"*.sh
    # What was staged, so a result can name the tree it measured.
    {
        echo "staged_at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "head: $(git -C "$repo" rev-parse HEAD 2>/dev/null || echo unknown)"
        echo "dirty_skill_surface: $(git -C "$repo" status --porcelain -- SKILL.md scripts references 2>/dev/null | wc -l | tr -d ' ')"
        echo "claude: $(claude --version 2>/dev/null || echo unknown)"
    } > "$view/STAGED"
    local entries
    entries=$(find "$view" | wc -l | tr -d ' ')
    echo "stage: view at ${view#"$repo"/} holds $entries entries (limit 20000)"
}
