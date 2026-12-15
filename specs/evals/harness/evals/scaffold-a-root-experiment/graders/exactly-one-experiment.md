---
type: file_exists
path: .eval/one-new-experiment
weight: 3
---

Written by the Stop hook only when the project holds exactly one experiment
directory and it is under `experiments/families/lr_schedule/`. Two directories
(a retry left behind) or one in another family is red. `.eval/` is deleted by
the hook before it looks, so a file the agent writes here does not survive.
