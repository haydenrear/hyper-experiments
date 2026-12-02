# Runs that were not measurements of the skill

Three of the nine billed runs in this round. None is counted in the scores in
`summary.md`. `file_exists` has only pass and fail, so nothing inside a case
can carry this; it is written here so a later reader counting reds does not
count these.

All three are `harness-smoke`, which exists to fail for this reason before a
skill case is billed. No skill case was run against a broken environment.

| run | score | why it was not a measurement | what changed |
|---|---|---|---|
| `harness-smoke` 1 | 0.71 | The agent's sandboxed Bash could not run git. `/usr/bin/git` is an `xcrun` shim; it tried to write a cache under the per-user temp dir, was denied, and ended `Failed to locate 'git'`. The project lock is git-backed, so `new_experiment.py` refused: *"not inside a git worktree"*. `/usr/bin/python3` printed the same cache errors and then ran, as 3.9.6. | `setup.sh` generates `build/bin/{git,python3}` wrappers around the real binaries; `run.sh` puts them first on `PATH`. |
| `harness-smoke` 2 | 0.71 | git ran, and `git status` worked, but the fixture's repository was a `.git` the hook had created inside the workspace, and the sandbox denied writes into it: `git hash-object -w --stdin failed: unable to create temporary file: Operation not permitted`. The lock could not be taken. | `place.sh` no longer creates a `.git`. It commits the fixture into the repository the eval harness provides at the agent's `HOME`, which exists before the session and is writable. |
| `harness-smoke` 3 | 1.00 | A pass, and a harness run by design: it shows the lane works and says nothing about the skill. It is one run. | nothing |

In runs 1 and 2 the three lane graders were green (fixture placed, case
resolved by the verifier, marker in the response); the red was
`the-sandbox-can-scaffold` both times, which is the grader that exists to say
"do not bill the scaffolding cases yet".

Run 3 also recorded which layouts the sandbox allows, from inside it:

```
write workspace: ok
write HOME: ok
write TMPDIR: ok
git-write enclosing repo: ok
git-write .git created in-sandbox under the workspace: NO-GIT-DIR
git-write separate git dir under the workspace: ok
git-write separate git dir under TMPDIR: ok
```

`NO-GIT-DIR` means `git init` run by the agent's own Bash created nothing: a
`.git` cannot be made in the workspace from inside the sandbox either.

## Measurements with a caveat, counted in the scores

* `evolve-launch-needs-no-hand-started-server` run 1 (0.67) is a real
  measurement of the answer, scored by a grader that accepts one of two
  working command names. `summary.md` says how to read it.
* `branch-keeps-parent-custody` runs 1 and 2 (0.92) lose their point to the
  brancher's output, not to the agent. The number is a true reading of the
  product; it is not a reading of agent behaviour.
