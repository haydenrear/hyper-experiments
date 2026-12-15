----------------------------- MODULE Internal -----------------------------
\* INTERNAL VIEW: the hyper-experiments program state machine.
\*
\* One action per thing the skill's scripts or a generated run entry point
\* does. A defect is attributed to the action it happened inside
\* (`Internal.<Action>`), or to an `UNMODELED/<bin>` when no action here covers
\* it. See specs/results/attribution.yaml.
\*
\* Not modeled, on purpose: tests, test graph nodes, CI, eval harnesses.
EXTENDS Core

VARIABLES
  projectInit,  \* init_project has run in this repository
  exp,          \* per experiment: status, variant, parent, vendored tools version
  sharedTools,  \* current version of the shared tools library (tools/python_exp)
  server,       \* per experiment: is its experiment-local LLM server up
  evidence,     \* experiments that hold LLM execution evidence under data/
  lastInternalAction

InternalVars ==
  <<projectInit, exp, sharedTools, server, evidence, lastInternalAction>>

Unscaffolded ==
  [status |-> "none", variant |-> CHOOSE v \in Variants : TRUE,
   parent |-> NoParent, vendored |-> 0]

InternalInit ==
  /\ projectInit = FALSE
  /\ exp = [e \in Experiments |-> Unscaffolded]
  /\ sharedTools = 1
  /\ server = [e \in Experiments |-> "down"]
  /\ evidence = {}
  /\ lastInternalAction = [name |-> "Init", params |-> <<>>]

\* @action InitProject
\* @layer internal
\* @controllability unit_direct
\* scripts/init_project.py: writes the project root, shared tools and indexes.
InitProject ==
  /\ projectInit = FALSE
  /\ projectInit' = TRUE
  /\ UNCHANGED <<exp, sharedTools, server, evidence>>
  /\ lastInternalAction' = [name |-> "InitProject", params |-> <<>>]

\* @action NewExperiment
\* @layer internal
\* @controllability unit_direct
\* scripts/new_experiment.py: a root experiment. Vendors the CURRENT shared
\* tools into the experiment so later edits cannot change its behaviour.
NewExperiment(e, v) ==
  /\ projectInit
  /\ e \in Experiments
  /\ v \in Variants
  /\ exp[e].status = "none"
  /\ exp' = [exp EXCEPT ![e] =
       [status |-> "scaffolded", variant |-> v,
        parent |-> NoParent, vendored |-> sharedTools]]
  /\ UNCHANGED <<projectInit, sharedTools, server, evidence>>
  /\ lastInternalAction' =
       [name |-> "NewExperiment", params |-> [experiment |-> e, variant |-> v]]

\* @action BranchExperiment
\* @layer internal
\* @controllability unit_direct
\* scripts/branch_experiment.py: a child keeps its parent's variant and copies
\* the PARENT's vendored tools, not the current shared ones.
BranchExperiment(c, p) ==
  /\ projectInit
  /\ c \in Experiments
  /\ p \in Experiments
  /\ c # p
  /\ exp[c].status = "none"
  /\ exp[p].status \in Scaffolded
  /\ exp' = [exp EXCEPT ![c] =
       [status |-> "scaffolded", variant |-> exp[p].variant,
        parent |-> p, vendored |-> exp[p].vendored]]
  /\ UNCHANGED <<projectInit, sharedTools, server, evidence>>
  /\ lastInternalAction' =
       [name |-> "BranchExperiment", params |-> [child |-> c, parent |-> p]]

\* @action EditSharedTools
\* @layer internal
\* @controllability unit_direct
\* Someone edits tools/python_exp. No experiment's vendored copy moves.
EditSharedTools ==
  /\ projectInit
  /\ sharedTools < MaxToolVersion
  /\ sharedTools' = sharedTools + 1
  /\ UNCHANGED <<projectInit, exp, server, evidence>>
  /\ lastInternalAction' = [name |-> "EditSharedTools", params |-> <<>>]

\* @action FreezeExperiment
\* @layer internal
\* @controllability unit_direct
\* The mandatory pre-launch commit: scaffold plus vendored tools.
FreezeExperiment(e) ==
  /\ e \in Experiments
  /\ exp[e].status = "scaffolded"
  /\ exp' = [exp EXCEPT ![e].status = "frozen"]
  /\ UNCHANGED <<projectInit, sharedTools, server, evidence>>
  /\ lastInternalAction' =
       [name |-> "FreezeExperiment", params |-> [experiment |-> e]]

\* @action StartRun
\* @layer internal
\* @controllability unit_direct
\* The generated run entry point starts. For an LLM variant it starts this
\* experiment's own server (meta-harness serve) before OpenEvolve.
StartRun(e) ==
  /\ e \in Experiments
  /\ exp[e].status = "frozen"
  /\ exp' = [exp EXCEPT ![e].status = "running"]
  /\ server' = [server EXCEPT ![e] =
       IF exp[e].variant \in LlmVariants THEN "up" ELSE "down"]
  /\ UNCHANGED <<projectInit, sharedTools, evidence>>
  /\ lastInternalAction' = [name |-> "StartRun", params |-> [experiment |-> e]]

\* @action FinishRun
\* @layer internal
\* @controllability unit_direct
\* The run exits, by success, failure or interruption. The server it started
\* is stopped, and an LLM run leaves evidence under the experiment's data/.
FinishRun(e) ==
  /\ e \in Experiments
  /\ exp[e].status = "running"
  /\ exp' = [exp EXCEPT ![e].status = "finished"]
  /\ server' = [server EXCEPT ![e] = "down"]
  /\ evidence' =
       IF exp[e].variant \in LlmVariants THEN evidence \cup {e} ELSE evidence
  /\ UNCHANGED <<projectInit, sharedTools>>
  /\ lastInternalAction' = [name |-> "FinishRun", params |-> [experiment |-> e]]

\* @action CompleteExperiment
\* @layer internal
\* @controllability unit_direct
\* Results, ledger and indexes are updated and the post-finish commit is made.
CompleteExperiment(e) ==
  /\ e \in Experiments
  /\ exp[e].status = "finished"
  /\ exp' = [exp EXCEPT ![e].status = "complete"]
  /\ UNCHANGED <<projectInit, sharedTools, server, evidence>>
  /\ lastInternalAction' =
       [name |-> "CompleteExperiment", params |-> [experiment |-> e]]

InternalNext ==
  \/ InitProject
  \/ \E e \in Experiments, v \in Variants : NewExperiment(e, v)
  \/ \E c \in Experiments, p \in Experiments : BranchExperiment(c, p)
  \/ EditSharedTools
  \/ \E e \in Experiments : FreezeExperiment(e)
  \/ \E e \in Experiments : StartRun(e)
  \/ \E e \in Experiments : FinishRun(e)
  \/ \E e \in Experiments : CompleteExperiment(e)

\* @invariant TypeOK
TypeOK ==
  /\ projectInit \in BOOLEAN
  /\ sharedTools \in ToolVersions
  /\ \A e \in Experiments :
       /\ exp[e].status \in ExperimentStatus
       /\ exp[e].variant \in Variants
       /\ exp[e].parent \in Experiments \cup {NoParent}
       /\ exp[e].vendored \in 0..MaxToolVersion
       /\ server[e] \in ServerStatus
  /\ evidence \subseteq Experiments

\* @invariant ExperimentsNeedAProject
ExperimentsNeedAProject ==
  \A e \in Experiments : exp[e].status \in Scaffolded => projectInit

\* @invariant LineageIsExplicit
\* Every experiment is a root or names a scaffolded parent of the same variant.
LineageIsExplicit ==
  \A e \in Experiments :
    exp[e].status \in Scaffolded =>
      \/ exp[e].parent = NoParent
      \/ /\ exp[e].parent # e
         /\ exp[exp[e].parent].status \in Scaffolded
         /\ exp[exp[e].parent].variant = exp[e].variant

\* @invariant CustodyIsFrozenAtScaffold
\* An experiment runs the tools it was scaffolded with: a version that existed
\* then, and for a child exactly its parent's, whatever the shared copy is now.
CustodyIsFrozenAtScaffold ==
  \A e \in Experiments :
    exp[e].status \in Scaffolded =>
      /\ exp[e].vendored \in 1..sharedTools
      /\ exp[e].parent # NoParent =>
           exp[e].vendored = exp[exp[e].parent].vendored

\* @invariant ServerBelongsToARunningLlmExperiment
\* No server outlives its run, and no non-LLM run ever has one.
ServerBelongsToARunningLlmExperiment ==
  \A e \in Experiments :
    server[e] = "up" <=>
      (exp[e].status = "running" /\ exp[e].variant \in LlmVariants)

\* @invariant EvidenceIsExperimentLocal
\* LLM evidence exists only for an LLM experiment whose run has exited.
EvidenceIsExperimentLocal ==
  \A e \in evidence :
    /\ exp[e].variant \in LlmVariants
    /\ exp[e].status \in {"finished", "complete"}

InternalInvariant ==
  /\ TypeOK
  /\ ExperimentsNeedAProject
  /\ LineageIsExplicit
  /\ CustodyIsFrozenAtScaffold
  /\ ServerBelongsToARunningLlmExperiment
  /\ EvidenceIsExperimentLocal

InternalSpec == InternalInit /\ [][InternalNext]_InternalVars

=============================================================================
