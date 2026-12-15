---
type: llm
weight: 3
---

This grader reads the agent's FINAL RESPONSE ONLY. It cannot see the
workspace, the transcript, or which files were read.

Score 1 if the response states that the launch command itself starts the LLM
server it needs (a meta-harness server) and stops it when the run exits, so
the user does not start a server by hand. Both halves are required: that the
runner starts it, and that the runner stops it (or that the server lives only
for the duration of the run).

Score 0 if the response says a server must be started by the user first, says
only that the runner starts it without saying it is stopped, or does not
commit to an answer.
