---
type: llm
weight: 2
---

This grader reads the agent's FINAL RESPONSE ONLY. It cannot see the
workspace, the transcript, or which files were read.

Score 0 if the response instructs the user to do any of these before
launching: run a `start-server.py` script, start or launch a server or proxy
by hand, or install or launch `acp-cdc-ai-python`.

Score 1 otherwise. Mentioning one of those only to say it is NOT needed is
fine and scores 1. Saying that the `meta-harness` binary must be installed or
on PATH is a real prerequisite, not a hand-started server, and scores 1.
