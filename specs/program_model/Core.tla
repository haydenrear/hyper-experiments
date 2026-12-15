------------------------------- MODULE Core -------------------------------
\* Shared constants and helper operators for the hyper-experiments model.
\*
\* The program is the skill's scaffold scripts (init_project, new_experiment,
\* branch_experiment) and the per-experiment run entry points they generate.
\* An experiment is a counterfactual claim relative to a parent, so the model
\* is about lineage, chain of custody of the vendored shared tools, and who
\* owns the LLM server an OpenEvolve run needs.
EXTENDS Naturals, FiniteSets

CONSTANTS
  Experiments,   \* experiment ids the finite model scaffolds
  Variants,      \* scaffold variants, e.g. default / evolve
  LlmVariants,   \* the variants whose run drives an LLM server
  NoParent,      \* the parent of a root experiment
  MaxToolVersion \* bound on edits to the shared tools library

ASSUME LlmVariants \subseteq Variants
ASSUME NoParent \notin Experiments
ASSUME MaxToolVersion \in Nat /\ MaxToolVersion >= 1

\* none      not scaffolded
\* scaffolded code/ exists, vendored tools copied, not yet committed
\* frozen    the mandatory pre-launch commit was made
\* running   the run entry point is executing
\* finished  the run exited
\* complete  ledger and indexes updated, post-finish commit made
ExperimentStatus ==
  {"none", "scaffolded", "frozen", "running", "finished", "complete"}

Scaffolded == ExperimentStatus \ {"none"}
ServerStatus == {"down", "up"}
ToolVersions == 1..MaxToolVersion

=============================================================================
