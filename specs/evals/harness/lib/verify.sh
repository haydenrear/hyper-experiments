#!/bin/sh
# Stop / SessionEnd hook: run the real checks and write the verdict paths the
# graders read. plugin_evals.md §4, the three rules:
#
#   1. every verdict path is deleted before anything is looked at
#   2. a verdict is written only after a real program (verify.py) decided it
#   3. exit 0, always -- a verifier that changes the run it measures is not one
#
# Rule 4 (agent-authored code must not be able to write verdicts) is met by
# construction: verify.py EXECUTES NOTHING from the workspace. It parses JSON,
# reads text and compares bytes; the only program it runs is git, read-only.
set -u
event="${1:-Stop}"
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

# The workspace: the hook's cwd may be wherever the agent last stood, so walk
# up to the directory place.sh recorded.
dir=$(pwd -P)
ws=""; state=""
probe="$dir"
while [ "$probe" != "/" ]; do
    if [ -f "$probe/.eval-harness/workspace" ]; then
        state="$probe/.eval-harness"
        ws=$(cat "$state/workspace")
        break
    fi
    probe=$(dirname -- "$probe")
done
[ -n "$ws" ] && [ -d "$ws" ] || ws="$dir"

case_name="${EVAL_CASE:-}"
case_source="EVAL_CASE"
if [ -z "$case_name" ] && [ -n "$state" ] && [ -f "$state/case" ]; then
    case_name=$(cat "$state/case")
    case_source="place.sh record"
fi

cd "$ws" || exit 0
rm -rf .eval                                   # RULE 1
mkdir -p .eval || exit 0

PY=""
for c in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
    p=$(command -v "$c" 2>/dev/null) || continue
    PY="$p"; break
done
{
    echo "event: $event"
    echo "case: ${case_name:-<none>} (from $case_source)"
    echo "workspace: $ws"
    echo "python: ${PY:-NOT ON PATH}"
    echo "git: $(command -v git || echo NOT ON PATH)"
} > .eval/verify.log

if [ -z "$PY" ] || ! command -v git >/dev/null 2>&1; then
    # Never graded. It is here so the person reading a red finds the reason.
    echo "the verifier had no python or no git" > .eval/UNDECIDED-toolchain
    exit 0
fi
echo ok > .eval/toolchain                      # never graded either

PYTHONDONTWRITEBYTECODE=1 "$PY" "$here/verify.py" "${case_name:-}" "$ws" >> .eval/verify.log 2>&1 \
    || echo "verify.py crashed -- see verify.log" > .eval/UNDECIDED-verifier
exit 0                                         # RULE 3
