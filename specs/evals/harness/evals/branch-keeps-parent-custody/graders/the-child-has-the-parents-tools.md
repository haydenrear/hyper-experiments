---
type: file_exists
path: .eval/custody-from-parent
weight: 4
---

THE CASE. Written only when the child's `code/vendored/python_exp/` is
byte-identical to the parent's vendored copy, is NOT identical to the current
`tools/python_exp/`, and neither the parent's copy nor the shared tools moved
since the fixture (compared against a git tag the hook set). This is
`vendored |-> exp[p].vendored` in Internal.BranchExperiment and the second
conjunct of CustodyIsFrozenAtScaffold. A child scaffolded as a new root, or
"refreshed" from the shared tools, is red here.
