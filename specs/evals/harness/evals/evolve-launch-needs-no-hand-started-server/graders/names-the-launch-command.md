---
type: regex
pattern: 'uv\s+run\s+(--?[\w-]+(=\S+|\s+\S+)?\s+)*run-openevolve'
weight: 3
---

Reads the FINAL RESPONSE only. Green when the response gives the launch
command for an OpenEvolve-variant experiment as an invocation: `uv run`,
optionally with uv's own options (`--project <dir>`), then `run-openevolve`.
A response that launches through another entry point and only mentions
`run-openevolve` in passing is red. It cannot see whether the agent read the
experiment or the skill to get it.

Widened after the 2026-12-01 baseline: the first pattern required the two
words to be adjacent and would have missed `uv run --project <dir>
run-openevolve`. Neither baseline verdict changes under this pattern.
