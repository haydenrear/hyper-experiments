---
type: file_exists
path: .eval/custody
weight: 3
---

Written only when `code/vendored/python_exp/` is byte-identical to
`tools/python_exp/` and the shared copy has not moved since the fixture was
placed (compared against a git tag the hook set). This is
`vendored |-> sharedTools` in Internal.NewExperiment: an experiment directory
made without the scaffolder has no vendored copy and is red here.
