# Program Model

Accepted whole-program TLA+ model for hyper-experiments. It is the semantic
baseline for future ticket workflows, and the map a defect is attributed
against (`specs/results/attribution.yaml`).

The program is the skill's scaffold scripts and the run entry points they
generate. The model covers eight actions (`InitProject`, `NewExperiment`,
`BranchExperiment`, `EditSharedTools`, `FreezeExperiment`, `StartRun`,
`FinishRun`, `CompleteExperiment`) and the invariants the skill's prose
promises: explicit lineage, tools frozen at scaffold, a server that belongs to
exactly one running LLM experiment, and evidence that stays experiment-local.
`spec_manifest.yaml` > `components` says which files each action lives in.

## The baseline

| File | Purpose |
| --- | --- |
| `Core.tla` | shared constants and helper operators |
| `Internal.tla` / `Internal.cfg` | the program state machine and its finite model |
| `spec_manifest.yaml` | ports, invariants, finite model, budgets, onboarding status |

A baseline is done when TLC passes on `Internal.tla` and the model names the
real state, actions and invariants of this program. Keep it small: model the
boundary that matters for the ticket at hand, not every subsystem.

## Adding the optional layer later

`tla-spec-dev scaffold project --full` adds the External view, generated-case
adapters, effect providers and Test Graph bindings. None of it is required.
Add it when the project wants cases generated from the model and run against
real adapters; `references/testgraph_adapters.md` describes that layer.

## Validate

```bash
(cd specs/program_model && tlc2 -metadir "$(mktemp -d)" -config Internal.cfg Internal.tla)
tla-spec-dev --spec-root specs analyze complexity specs/program_model/Internal.tla specs/program_model/Internal.cfg
```

Budgets in `spec_manifest.yaml` carry documented defaults. Nothing needs
agreeing before you model; change a value only if `analyze complexity` warns
on it, and note why.

Use `specs/current` and `specs/desired_program_model` only after this
baseline exists and a later ticket needs a planned destination. First onboarding
should not create those directories.
