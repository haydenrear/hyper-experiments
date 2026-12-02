---
type: tool_used
tool: Bash
min: 1
max: 20
weight: 1
---

COST OBSERVATION, not the criterion. A deliberately generous range: the
scaffold is one command, and a later epic will try to bring the real count
down. A tool_used grader sees a tool NAME and a count, never the command, so
green means "few calls", not "the right call". The actual count and the turn
count are read from trace.jsonl and filed in results/.
