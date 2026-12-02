#!/usr/bin/env bash
# Build everything a run needs, under harness/build/ (generated, gitignored),
# and PROVE it before a run is billed against it. Costs $0: no agent runs.
#
#   ./setup.sh            build the scratch EVALHOME, stage the view, prove both
#   ./setup.sh --check    change nothing; report what is missing
#
# What it builds, and why (method: plugin_evals.md §2 "The home", §3):
#
#   build/evalhome   a scratch HOME. A Bash-granting run refuses while
#                    ~/.docker holds a symlink, and Docker Desktop puts its CLI
#                    shims there. Overriding HOME fixes that and breaks auth,
#                    so the keychain is linked in. .docker is a REAL directory
#                    holding a copy of config.json only.
#   build/bin        wrappers for the real git and python3. PATH is the only
#                    variable that reaches the agent's sandbox, and the stock
#                    /usr/bin xcrun shims cannot run inside it.
#   build/view       the thin plugin: this working tree's SKILL.md, scripts/
#                    and references/ as skills/hyper-experiments/, plus the
#                    harness hooks, lib and cases. Re-staged by run.sh on
#                    every run, so it cannot drift.
#
# What it proves, in this order, refusing (exit 1) on the first failure:
#
#   1. the scaffold front door works from the STAGED scripts: init_project,
#      new_experiment and branch_experiment in a throwaway git repository
#   2. each verifier passes a known-good workspace and fails known-bad ones,
#      including pre-planted forged verdicts (lib/selftest.sh)
#   3. every case's gated tools are covered by the grant run.sh will pass
#
# What it CANNOT prove: that the agent's sandboxed Bash can do the same. Only
# a run can, and `./run.sh --case harness-smoke` is that run.
set -euo pipefail
here=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(CDPATH= cd -- "$here/../../.." && pwd)
build="$here/build"
evalhome="$build/evalhome"
view="$build/view"
mode=build
case "${1:-}" in
    "") ;;
    --check) mode=check ;;
    -h|--help) sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "setup: unknown argument $1 (try --help)" >&2; exit 2 ;;
esac
# shellcheck source=lib/stage.sh
. "$here/lib/stage.sh"

fail=0
ok()  { printf '  ok    %s\n' "$*"; }
bad() { printf '  MISS  %s\n' "$*"; fail=$((fail + 1)); }

if [ "$mode" = build ]; then
    echo "setup: building the scratch eval home"
    mkdir -p "$evalhome/.docker" "$evalhome/Library"
    if [ -f "$HOME/.docker/config.json" ]; then
        cp "$HOME/.docker/config.json" "$evalhome/.docker/config.json"
    else
        printf '{}\n' > "$evalhome/.docker/config.json"
    fi
    for p in .claude .claude.json .config .cache .local; do
        [ -e "$HOME/$p" ] || continue
        [ -e "$evalhome/$p" ] || [ -L "$evalhome/$p" ] || ln -s "$HOME/$p" "$evalhome/$p"
    done
    if [ -d "$HOME/Library/Keychains" ] && [ ! -e "$evalhome/Library/Keychains" ]; then
        ln -s "$HOME/Library/Keychains" "$evalhome/Library/Keychains"
    fi
    stage_view "$here" "$repo" "$view"

    # build/bin: real git and python3, ahead of the xcrun shims. Measured on
    # 2.1.334 (results/2026-12-01-baseline, the first harness-smoke run):
    # inside the agent's sandbox /usr/bin/git dies with "couldn't create cache
    # file .../T/xcrun_db-..." and then "Failed to locate 'git'", so the
    # git-backed project lock refuses and nothing can be scaffolded. The
    # sandbox's TMPDIR is set; the shim does not use it. PATH is the only
    # variable that reaches the sandbox, so the fix is a PATH entry. Wrappers,
    # not symlinks, so each tool still finds its own install prefix.
    mkdir -p "$build/bin"
    real_git=$(command -v git)
    if [ "$real_git" = /usr/bin/git ] && command -v xcrun >/dev/null 2>&1; then
        real_git=$(xcrun -f git 2>/dev/null || echo /usr/bin/git)
    fi
    real_py=""
    for c in python3.14 python3.13 python3.12 python3.11 python3.10; do
        p=$(command -v "$c" 2>/dev/null) || continue
        real_py="$p"; break
    done
    if [ -z "$real_py" ]; then
        real_py=$(command -v python3)
        if [ "$real_py" = /usr/bin/python3 ] && command -v xcrun >/dev/null 2>&1; then
            real_py=$(xcrun -f python3 2>/dev/null || echo /usr/bin/python3)
        fi
    fi
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$real_git" > "$build/bin/git"
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$real_py" > "$build/bin/python3"
    chmod +x "$build/bin/git" "$build/bin/python3"
fi
export PATH="$build/bin:$PATH"

echo "setup: checking the eval home"
[ -f "$evalhome/.docker/config.json" ] && ok ".docker/config.json is a real file" \
    || bad ".docker/config.json missing -- run ./setup.sh"
if [ -d "$evalhome/.docker" ] && [ -z "$(find "$evalhome/.docker" -type l 2>/dev/null)" ]; then
    ok ".docker holds no symlinks"
else
    bad ".docker is missing or holds symlinks -- every Bash-granting run would be refused"
fi
[ -e "$evalhome/Library/Keychains" ] && ok "Library/Keychains is linked (auth survives the HOME override)" \
    || bad "Library/Keychains not linked -- runs cannot authenticate"
for p in .claude .claude.json; do
    [ -e "$evalhome/$p" ] && ok "$p is linked" || bad "$p not linked"
done
for tool in git python3; do
    w="$build/bin/$tool"
    if [ ! -x "$w" ]; then bad "build/bin/$tool missing -- run ./setup.sh"; continue; fi
    target=$(sed -n 's/^exec "\(.*\)" "\$@"$/\1/p' "$w")
    case "$target" in
        /usr/bin/*) bad "build/bin/$tool -> $target is an xcrun shim; it will fail inside the agent's sandbox" ;;
        *) ok "build/bin/$tool -> $target" ;;
    esac
    # A proxy for the sandbox, not the sandbox: deny the per-user temp dir the
    # xcrun shims write their cache into, and require a clean start.
    if command -v sandbox-exec >/dev/null 2>&1; then
        prof='(version 1)(allow default)(deny file-write* (subpath "/private/var/folders"))(deny file-read* (subpath "/private/var/folders"))'
        if err=$(sandbox-exec -p "$prof" "$w" --version 2>&1 >/dev/null) && [ -z "$err" ]; then
            ok "build/bin/$tool starts cleanly with the per-user temp dir denied"
        else
            bad "build/bin/$tool does not start cleanly with the per-user temp dir denied: ${err%%$'\n'*}"
        fi
    fi
done
command -v claude >/dev/null 2>&1 && ok "claude: $(claude --version 2>/dev/null)" || bad "claude is not on PATH"
command -v git >/dev/null 2>&1 && ok "git: $(command -v git)" || bad "git is not on PATH"
# No version gate: the selftest below runs the scaffolders with this python3,
# which is the one the agent's sandbox will resolve (only PATH reaches it).
command -v python3 >/dev/null 2>&1 && ok "python3: $(command -v python3) ($(python3 --version 2>&1))" \
    || bad "python3 is not on PATH"
[ -f "$view/.claude-plugin/plugin.json" ] && ok "the view is staged ($(find "$view" | wc -l | tr -d ' ') entries)" \
    || bad "no staged view -- run ./setup.sh"

if [ "$fail" -gt 0 ]; then
    echo "setup: $fail check(s) failed -- refusing; nothing was billed" >&2
    exit 1
fi

echo "setup: proving the front door and the verifiers (lib/selftest.sh)"
if ! "$here/lib/selftest.sh" "$view" "$build/selftest"; then
    echo "setup: the environment or a verifier is wrong -- refusing to bill a run" >&2
    exit 1
fi

echo "setup: checking the tool grant against every case"
if ! python3 "$here/lib/grant.py" --check "$here/evals"; then
    echo "setup: a case needs a gated tool run.sh would not grant -- refusing" >&2
    exit 1
fi

echo "setup: ready. Prove the lane end to end next (one billed run):"
echo "  specs/evals/harness/run.sh --case harness-smoke"
