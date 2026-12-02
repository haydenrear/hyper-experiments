#!/usr/bin/env bash
# The documented run command.
#
#   specs/evals/harness/run.sh --case harness-smoke
#   specs/evals/harness/run.sh --case scaffold-a-root-experiment --runs 2
#   specs/evals/harness/run.sh --case 'branch-*' --runs 2 --keep-temp
#
# --case is REQUIRED. Case discovery is a recursive glob; naming the cases is
# the only way to know what was billed (plugin_evals.md §2).
#
# Every other argument is passed to `claude plugin eval`. What this script
# fixes, each for a reason in plugin_evals.md:
#
#   HOME=build/evalhome      the Docker-symlink refusal, with auth kept
#   the view is re-staged    so the run grades this working tree, now
#   --ablation none          the fixture is placed by a plugin hook; a
#                            no-plugin arm would get an empty workspace
#   --allow-tools            derived from the selected cases' allowed_tools
#   --keep-temp              always: the trace is the evidence, not the score
#   --no-publish             the HTML report stays on this machine
#   --json                   the full result, under build/results/
#   PATH=build/bin:$PATH     real git and python3 ahead of the xcrun shims,
#                            which fail inside the agent's sandbox
#
# After the run it prints, per kept sandbox, the tool-call and turn counts read
# from trace.jsonl (lib/trace_summary.py). Read the trace before the score.
set -euo pipefail
here=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(CDPATH= cd -- "$here/../../.." && pwd)
build="$here/build"
evalhome="$build/evalhome"
view="$build/view"
# shellcheck source=lib/stage.sh
. "$here/lib/stage.sh"

case_glob=""
runs=1
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --case) case_glob="${2:-}"; shift 2 ;;
        --case=*) case_glob="${1#--case=}"; shift ;;
        --runs) runs="${2:-1}"; shift 2 ;;
        --runs=*) runs="${1#--runs=}"; shift ;;
        -h|--help) sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) args+=("$1"); shift ;;
    esac
done
if [ -z "$case_glob" ]; then
    echo "run: --case <glob> is required (cases: $(ls "$here/evals" | tr '\n' ' '))" >&2
    exit 2
fi
if [ ! -f "$evalhome/.docker/config.json" ] || [ ! -e "$evalhome/Library/Keychains" ]; then
    echo "run: no scratch eval home -- run specs/evals/harness/setup.sh first" >&2
    exit 2
fi

grant=$(python3 "$here/lib/grant.py" "$here/evals" "$case_glob") || exit 2
grant_args=()
# shellcheck disable=SC2206
[ -n "$grant" ] && grant_args=(--allow-tools $grant)

stage_view "$here" "$repo" "$view"

# PATH is the only variable that reaches the agent's sandbox, and on a stock
# macOS /usr/bin/git and /usr/bin/python3 are xcrun shims that cannot run in
# it. setup.sh generated real-binary wrappers; put them first.
if [ ! -x "$build/bin/git" ] || [ ! -x "$build/bin/python3" ]; then
    echo "run: no build/bin wrappers -- run specs/evals/harness/setup.sh first" >&2
    exit 2
fi
export PATH="$build/bin:$PATH"

stamp=$(date -u +%Y%m%dT%H%M%SZ)
out="$build/results/$stamp-$(printf '%s' "$case_glob" | tr -c 'A-Za-z0-9_.-' '_')"
mkdir -p "$out"
cp "$view/STAGED" "$out/STAGED"
echo "run: case '$case_glob', runs $runs, grant '${grant:-none}'"
echo "run: results and log under ${out#"$repo"/}"

set +e
HOME="$evalhome" CLAUDE_CODE_WALNUT_SPIRE=1 claude plugin eval "$view" \
    --case "$case_glob" \
    --runs "$runs" \
    --ablation none \
    --trust-plugin \
    --keep-temp \
    --no-publish \
    --output-dir "$out" \
    --json "$out/result.json" \
    ${grant_args[@]+"${grant_args[@]}"} \
    ${args[@]+"${args[@]}"} 2>&1 | tee "$out/run.log"
status=${PIPESTATUS[0]}
set -e

python3 "$here/lib/trace_summary.py" --collect "$out" || true
exit "$status"
