---
type: file_exists
path: .eval/run-config
weight: 2
---

Written only when `code/run_config.json` parses as JSON and carries
`variant: default`, `family: lr_schedule`, an `experiment_id` matching its
directory, and no parent. Internal.NewExperiment sets variant and
`parent = NoParent`.
