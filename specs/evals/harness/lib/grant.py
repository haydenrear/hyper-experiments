#!/usr/bin/env python3
"""The operator grant, derived from the cases rather than remembered.

    grant.py <evals-dir> <case-glob>      print the gated tools those cases need
    grant.py --check <evals-dir>          fail if a case names a gated tool this
                                          script would not grant

`--allow-tools` is separate from a case's `allowed_tools:`; a gated tool named
in the case and missing from the grant scores 0 as a skill failure
(plugin_evals.md §2). Reads `allowed_tools: [a, b]` with a regex so it needs
no YAML library in whatever python the operator has.
"""
from __future__ import annotations

import fnmatch
import re
import sys
from pathlib import Path

GATED = ("Bash", "Write", "Edit", "WebFetch")
INLINE = re.compile(r"^\s*allowed_tools:\s*\[([^\]]*)\]\s*$", re.M)
NAME = re.compile(r"^name:\s*(\S+)\s*$", re.M)


def cases(evals: Path):
    for path in sorted(evals.glob("*/case.yaml")):
        text = path.read_text(encoding="utf-8")
        name = NAME.search(text)
        tools = INLINE.search(text)
        yield path, (name.group(1) if name else None), (
            [t.strip() for t in tools.group(1).split(",") if t.strip()] if tools else None)


def main(argv: list) -> int:
    if len(argv) == 3 and argv[1] == "--check":
        bad = 0
        for path, name, tools in cases(Path(argv[2])):
            if name != path.parent.name:
                print(f"  MISS  {path.parent.name}: name: {name!r} does not match its directory")
                bad += 1
            if tools is None:
                print(f"  MISS  {path.parent.name}: allowed_tools is not an inline list this script can read")
                bad += 1
                continue
            unknown = [t for t in tools if t.startswith("mcp__")]
            if unknown:
                print(f"  MISS  {path.parent.name}: {unknown} would not be granted")
                bad += 1
            else:
                print(f"  ok    {path.parent.name}: grant = {' '.join(t for t in tools if t in GATED) or '(none)'}")
        return 1 if bad else 0
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    need = []
    matched = 0
    for _, name, tools in cases(Path(argv[1])):
        if name and fnmatch.fnmatchcase(name, argv[2]):
            matched += 1
            need += [t for t in (tools or []) if t in GATED and t not in need]
    if not matched:
        print(f"grant: no case matches {argv[2]!r}", file=sys.stderr)
        return 1
    print(" ".join(need))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
