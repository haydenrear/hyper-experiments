"""Entry point for {{experiment_id}} — {{title}} (agentic fitness variant).

Drives an OpenEvolve evolutionary search with agentic fitness reranking
for this experiment. The seed
program lives in `initial_program.py` (with EVOLVE-BLOCK markers around
the regions the LLM is allowed to mutate); the fitness function lives
in `evaluator.py` (`evaluate(program_path)` returning a metrics dict or
an `openevolve.evaluation_result.EvaluationResult`); the openevolve
configuration lives in `config.yaml`.

Run from the hyper-experiments project root:

    uv sync --project experiments/families/{{family}}/{{experiment_id}}-{{slug}}/code
    uv run --project experiments/families/{{family}}/{{experiment_id}}-{{slug}}/code run-openevolve

Or from inside this code directory:

    uv sync
    uv run run-openevolve

Required environment:

    OPENAI_API_KEY=...  # used regardless of the actual provider
                        # (set api_base in config.yaml for non-OpenAI).
                        # The default config.yaml points at a LOCAL
                        # OpenAI-compatible server on
                        # `http://localhost:8000/v1` and the local
                        # server typically ignores the key — this
                        # script defaults the key to a sentinel value
                        # when it's unset so the local path runs out
                        # of the box. Override with a real key when
                        # `api_base` points at a paid provider.

Local meta-harness server:

    The default `config.yaml` points at a local OpenAI-compatible
    server. That server is `meta-harness serve`: a Rust proxy that
    routes chat completions onto an ACP agent (Claude, Codex, Gemini)
    or an OpenAI-compatible backend, and records every execution as
    immutable evidence. When `config.yaml` points at localhost, this
    script starts one experiment-local `meta-harness serve --port 0`,
    waits for it with `meta-harness wait-ready`, overrides the loaded
    OpenEvolve config object with the port the OS picked, writes
    per-execution evidence to `data/meta-harness/evidence/`, and stops
    the server when the OpenEvolve run exits.

    The binary is resolved from `META_HARNESS_BIN`, then `meta-harness`
    on PATH, then `$SKILL_MANAGER_HOME/bin/cli/meta-harness`.

`run_baselines()` runs before the evolutionary search and is a no-op by
default — see `run_experiment.py` (default variant) and SKILL.md for the
when/how. For an evolve experiment, a "baseline" usually means the seed
program's score before evolution; openevolve records that automatically
in the database, so this hook only needs to be filled in for cross-
experiment comparisons.

SMOKE MODE: setting `OPENEVOLVE_SMOKE=1` short-circuits before any LLM
calls — it loads the config, validates that initial_program.py and
evaluator.py exist, and exits 0. Used by the scaffolder's `--smoke`
flag to verify reproducibility without spending API credits.
"""
from __future__ import annotations

import asyncio
import fnmatch
import json
import os
import shutil
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

from python_exp import hello
from python_exp.observability import (
    ExperimentObservability,
    configure_experiment_observability,
)

CODE_DIR = Path(__file__).resolve().parent
RUN_CONFIG_PATH = CODE_DIR / "run_config.json"

# Default API base for the local OpenAI-compatible server. Used only as
# a heuristic to decide whether a missing `OPENAI_API_KEY` should be
# defaulted to a sentinel: when the configured api_base points at
# localhost the key is ignored by the server, so a missing key is a
# soft-default rather than an error. Real (paid) providers still
# require the user to export a real key.
LOCAL_API_BASE_HOSTS = ("localhost", "127.0.0.1", "0.0.0.0")

# `meta-harness serve` writes this record under the experiment root once
# its listener is bound. It carries the port the OS picked for
# `--port 0`, so each evolve experiment runs its own server without a
# hard-coded port. `meta-harness wait-ready` reads it for us.
META_HARNESS_SERVER_INFO_FILENAME = ".meta-harness/server.json"
EXPERIMENT_ROOT_MARKER = "index.md"
META_HARNESS_READY_TIMEOUT_SECONDS = 180
META_HARNESS_READY_POLL_SECONDS = 5
META_HARNESS_STOP_TIMEOUT_SECONDS = 15


def load_run_config() -> dict:
    with RUN_CONFIG_PATH.open() as f:
        return json.load(f)


def _resolve(path_str: str) -> Path:
    """Resolve a path from run_config.json relative to this code/ dir."""
    return (CODE_DIR / path_str).resolve()


def run_baselines(config: dict) -> None:
    """Produce baselines specific to this experiment.

    For evolve experiments this is usually a no-op: openevolve's database
    records the seed program's evaluation as iteration 0, which is the
    natural intra-experiment baseline. Fill this in only when you need a
    cross-experiment baseline that isn't already cached under
    ``experiments/baselines/`` or ``experiments/families/<family>/baselines/``.
    """
    print("run_baselines: skipped (evolve seed is the intra-experiment baseline; "
          "fill in only for cross-experiment baselines).")


def _smoke_check(oe_cfg: dict) -> int:
    """Validate scaffolding without making any LLM calls."""
    initial = _resolve(oe_cfg["initial_program"])
    evaluator = _resolve(oe_cfg["evaluator"])
    config_file = _resolve(oe_cfg["config_file"])
    missing = [str(p) for p in (initial, evaluator, config_file) if not p.exists()]
    if missing:
        print("smoke: missing required files:", file=sys.stderr)
        for m in missing:
            print(f"  - {m}", file=sys.stderr)
        return 1
    print(f"smoke: initial_program={initial}")
    print(f"smoke: evaluator={evaluator}")
    print(f"smoke: config_file={config_file}")
    print("smoke: OK (no LLM calls made)")
    return 0


def _find_experiment_root(start: Path) -> Path | None:
    """Walk up from `start` looking for this experiment's root."""
    for candidate in (start, *start.parents):
        if (candidate / EXPERIMENT_ROOT_MARKER).exists() and (candidate / "code") == CODE_DIR:
            return candidate
    return None


def _api_base_is_local(api_base: str | None) -> bool:
    if not api_base:
        return False
    return any(host in api_base for host in LOCAL_API_BASE_HOSTS)


def _meta_harness_bin() -> str:
    """Locate the meta-harness binary.

    Order: `META_HARNESS_BIN`, `meta-harness` on PATH, then the
    skill-manager CLI directory (where the hyper-experiments skill's
    installer puts it).
    """
    raw = os.environ.get("META_HARNESS_BIN")
    if raw:
        path = Path(raw).expanduser()
        if not path.exists():
            raise RuntimeError(f"META_HARNESS_BIN={raw} does not exist")
        return str(path.resolve())
    found = shutil.which("meta-harness")
    if found:
        return found
    sm_home = Path(os.environ.get("SKILL_MANAGER_HOME", str(Path.home() / ".skill-manager")))
    managed = sm_home / "bin" / "cli" / "meta-harness"
    if managed.exists():
        return str(managed)
    raise RuntimeError(
        "meta-harness binary not found. Install the hyper-experiments skill "
        "through skill-manager (it installs meta-harness), put `meta-harness` "
        "on PATH, or set META_HARNESS_BIN."
    )


def _wait_for_meta_harness(
    binary: str,
    experiment_root: Path,
    proc: subprocess.Popen,
) -> dict:
    """Block until the server answers `/readyz`, or it exits, or we time out."""
    deadline = time.time() + META_HARNESS_READY_TIMEOUT_SECONDS
    last: str = ""
    while time.time() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"meta-harness exited early with code {proc.returncode}")
        try:
            waited = subprocess.run(
                [
                    binary,
                    "--project-root",
                    str(experiment_root),
                    "wait-ready",
                    "--timeout-seconds",
                    str(META_HARNESS_READY_POLL_SECONDS),
                ],
                cwd=experiment_root,
                capture_output=True,
                text=True,
                timeout=META_HARNESS_READY_POLL_SECONDS + 30,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired) as exc:
            last = str(exc)
            continue
        last = (waited.stdout or waited.stderr).strip()
        if waited.returncode != 0:
            continue
        try:
            ready = json.loads(waited.stdout.strip().splitlines()[-1])
        except (IndexError, json.JSONDecodeError):
            continue
        if ready.get("ready") and ready.get("base_url"):
            return {
                "base_url": str(ready["base_url"]).rstrip("/"),
                "pid": ready.get("pid"),
            }
    raise RuntimeError(f"meta-harness did not become ready; last wait-ready output={last!r}")


def _start_meta_harness(
    run_config: dict,
    observability: ExperimentObservability,
) -> tuple[subprocess.Popen, dict]:
    experiment_root = _find_experiment_root(CODE_DIR)
    if experiment_root is None:
        raise RuntimeError(f"could not locate this experiment's root from {CODE_DIR}")
    binary = _meta_harness_bin()

    data_dir = _resolve(run_config["paths"]["data"])
    evidence_dir = data_dir / "meta-harness" / "evidence"
    process_dir = data_dir / "meta-harness" / "process"
    evidence_dir.mkdir(parents=True, exist_ok=True)
    process_dir.mkdir(parents=True, exist_ok=True)
    stdout_path = process_dir / "stdout.log"
    stderr_path = process_dir / "stderr.log"

    env = observability.subprocess_env(os.environ, stage="meta-harness-launch")
    # Evidence is experiment data, so it lives under data/ with the rest
    # of this run's outputs rather than in the server's state directory.
    env["MH_EVIDENCE_ROOT"] = str(evidence_dir)

    print(f"openevolve: starting meta-harness ({binary}) with evidence dir={evidence_dir}")
    with stdout_path.open("ab") as out, stderr_path.open("ab") as err:
        proc = subprocess.Popen(
            [
                binary,
                "--project-root",
                str(experiment_root),
                "serve",
                "--host",
                "127.0.0.1",
                "--port",
                "0",
            ],
            cwd=experiment_root,
            stdout=out,
            stderr=err,
            env=env,
        )
    try:
        info = _wait_for_meta_harness(binary, experiment_root, proc)
    except RuntimeError as e:
        _stop_meta_harness(proc)
        raise RuntimeError(
            f"{e}. See {stdout_path} and {stderr_path} for server output."
        ) from e
    print(
        f"openevolve: meta-harness ready "
        f"(base_url={info['base_url']!r} pid={info['pid']})."
    )
    return proc, {
        **info,
        "info_path": str(experiment_root / META_HARNESS_SERVER_INFO_FILENAME),
        "evidence_dir": str(evidence_dir),
        "stdout_path": str(stdout_path),
        "stderr_path": str(stderr_path),
    }


def _stop_meta_harness(proc: subprocess.Popen | None) -> None:
    """Stop the server this script started.

    `meta-harness serve` shuts down gracefully on SIGINT and takes the
    agent processes it spawned with it. `proc` is the server itself, not
    a wrapper, so signalling it directly is safe.
    """
    if proc is None or proc.poll() is not None:
        return
    proc.send_signal(signal.SIGINT)
    try:
        proc.wait(timeout=META_HARNESS_STOP_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        print(
            "warning: meta-harness did not stop on SIGINT; terminating",
            file=sys.stderr,
        )
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
    print("openevolve: stopped meta-harness")


def _bind_local_api_base_to_meta_harness(cfg, server_info: dict | None) -> str | None:
    """Use the experiment-local meta-harness server's actual address."""
    api_base = getattr(cfg.llm, "api_base", None)
    if server_info is None:
        return api_base
    api_base = f"{server_info['base_url']}/v1"
    cfg.llm.api_base = api_base
    cfg.llm.update_model_params({"api_base": api_base}, overwrite=True)
    # The OpenEvolve fork still names these fields after acp-cdc-ai-python.
    # meta-harness accepts the same `/v1/harness-greeting` request, so the
    # fields now carry the meta-harness address.
    fitness = getattr(cfg, "fitness", None)
    agentic = getattr(fitness, "agentic", None) if fitness is not None else None
    if agentic is not None and getattr(agentic, "acp_cdc_ai_python", False):
        agentic.acp_cdc_ai_python_base_url = api_base
        experiment_root = _find_experiment_root(CODE_DIR)
        if experiment_root is not None and not agentic.acp_cdc_ai_python_cwd:
            agentic.acp_cdc_ai_python_cwd = str(experiment_root)
    print(f"openevolve: using experiment-local meta-harness api_base={api_base}")
    return api_base


def _configured_model_names(cfg) -> list[str]:
    names = []
    for model in getattr(cfg.llm, "models", []) or []:
        name = getattr(model, "name", None) or getattr(model, "model", None)
        if name is None and isinstance(model, dict):
            name = model.get("name") or model.get("model")
        if name is not None:
            names.append(str(name))
    return names


def _server_model_ids(api_base: str | None) -> list[str] | None:
    if not api_base:
        return None
    url = api_base.rstrip("/") + "/models"
    try:
        with urllib.request.urlopen(url, timeout=10) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
    except (OSError, urllib.error.URLError, json.JSONDecodeError) as e:
        print(f"warning: could not query {url} for available models: {e}",
              file=sys.stderr)
        return None
    data = payload.get("data", []) if isinstance(payload, dict) else []
    ids = []
    for item in data:
        if isinstance(item, dict) and item.get("id"):
            ids.append(str(item["id"]))
    return ids


def _validate_configured_models(api_base: str | None, cfg) -> None:
    configured = _configured_model_names(cfg)
    print("openevolve: configured model priority:")
    for name in configured:
        print(f"  - {name}")

    available = _server_model_ids(api_base)
    if available is None:
        return
    print("openevolve: server model routes:")
    for name in available:
        print(f"  - {name}")
    # meta-harness advertises a wildcard per provider (`CLAUDE_*`) until a
    # catalog has been discovered, so match with fnmatch, not equality.
    missing = [
        name
        for name in configured
        if not any(fnmatch.fnmatchcase(name, pattern) for pattern in available)
    ]
    if missing:
        print(
            "error: config.yaml names model(s) the OpenAI-compatible "
            "server does not route:",
            file=sys.stderr,
        )
        for name in missing:
            print(f"  - {name}", file=sys.stderr)
        print(
            "       Update code/config.yaml llm.models to a routed model id. "
            "meta-harness routes by prefix (CLAUDE_, OPEN_AI_, GEMINI_, "
            "OLLAMA_, VLLM_) followed by the provider's own model name, e.g. "
            "GEMINI_gemini-2.5-flash. List concrete ids with "
            "`meta-harness models --provider <name>`.",
            file=sys.stderr,
        )
        raise SystemExit(1)


def _ensure_api_key_for_local(api_base: str | None) -> None:
    """Default `OPENAI_API_KEY` to a sentinel when api_base points at a
    local server and no key is set. Local OpenAI-compatible servers
    (vLLM, Ollama, custom proxies) typically ignore the key but the
    OpenAI SDK rejects an empty string before the request is sent."""
    if os.environ.get("OPENAI_API_KEY"):
        return
    if not api_base:
        return
    if any(host in api_base for host in LOCAL_API_BASE_HOSTS):
        os.environ["OPENAI_API_KEY"] = "local-no-auth-required"
        print("openevolve: api_base looks local — defaulted "
              "OPENAI_API_KEY=local-no-auth-required (override with a "
              "real key when pointing at a paid provider).")


def _install_model_capacity_failover(run_config: dict) -> Path:
    """Install per-experiment model cooldown memory for OpenEvolve."""
    data_dir = _resolve(run_config["paths"]["data"])
    data_dir.mkdir(parents=True, exist_ok=True)
    state_path = data_dir / "openevolve_model_capacity.json"

    import openevolve_capacity

    openevolve_capacity.install(state_path)
    print(f"openevolve: model capacity memory={state_path}")
    print(f"openevolve: model capacity events={state_path.with_name('openevolve_model_capacity_events.jsonl')}")
    return state_path


async def _run_evolution(
    run_config: dict,
    observability: ExperimentObservability,
) -> int:
    # Imported lazily so the smoke path doesn't pay the openevolve import
    # cost (and so a missing openevolve install only fails the real run).
    _install_model_capacity_failover(run_config)

    from openevolve import OpenEvolve
    from openevolve.config import load_config

    oe_cfg = run_config["openevolve"]
    config_path = _resolve(oe_cfg["config_file"])
    initial_path = _resolve(oe_cfg["initial_program"])
    evaluator_path = _resolve(oe_cfg["evaluator"])
    output_dir = _resolve(run_config["paths"]["openevolve_output"])
    output_dir.mkdir(parents=True, exist_ok=True)

    cfg = load_config(str(config_path))
    server_proc = None
    server_info = None
    try:
        api_base = getattr(cfg.llm, "api_base", None)
        if _api_base_is_local(api_base):
            server_proc, server_info = _start_meta_harness(
                run_config,
                observability,
            )
        api_base = _bind_local_api_base_to_meta_harness(cfg, server_info)
        _validate_configured_models(api_base, cfg)
        _ensure_api_key_for_local(api_base)
        iterations = oe_cfg.get("iterations") or cfg.max_iterations
        target_score = oe_cfg.get("target_score")
        checkpoint = oe_cfg.get("checkpoint_resume")

        print(f"openevolve: initial_program={initial_path}")
        print(f"openevolve: evaluator={evaluator_path}")
        print(f"openevolve: config={config_path}")
        print(f"openevolve: output_dir={output_dir}")
        print(f"openevolve: iterations={iterations} target_score={target_score}")

        oe = OpenEvolve(
            initial_program_path=str(initial_path),
            evaluation_file=str(evaluator_path),
            config=cfg,
            output_dir=str(output_dir),
        )
        if checkpoint:
            ckpt = _resolve(checkpoint)
            if not ckpt.exists():
                print(f"error: checkpoint {ckpt} not found", file=sys.stderr)
                return 1
            print(f"openevolve: resuming from {ckpt}")
            oe.database.load(str(ckpt))

        observability.record_iteration(stage="openevolve-dispatch")
        best = await oe.run(
            iterations=iterations,
            target_score=target_score,
            checkpoint_path=str(_resolve(checkpoint)) if checkpoint else None,
        )
        observability.record_iteration(stage="openevolve-complete")

        print()
        print("openevolve: evolution complete.")
        print("best metrics:")
        for k, v in best.metrics.items():
            print(f"  {k}: {v}")
        return 0
    finally:
        _stop_meta_harness(server_proc)


def main() -> int:
    run_config = load_run_config()
    observability = configure_experiment_observability(
        run_config,
        code_dir=CODE_DIR,
    )
    try:
        print(
            f"Run config: {run_config['run_name']} "
            f"(family={run_config['family']}, variant={run_config.get('variant')})"
        )
        print(hello())
        if observability.trace_id is not None:
            print(f"Trace ID: {observability.trace_id}")
            print(f"Trace artifact: {observability.trace_artifact}")
        else:
            print("Trace ID: unavailable (business run continues)")

        run_baselines(run_config)

        if os.environ.get("OPENEVOLVE_SMOKE"):
            return _smoke_check(run_config["openevolve"])

        return asyncio.run(_run_evolution(run_config, observability))
    finally:
        observability.flush(
            timeout_millis=run_config.get("observability", {}).get(
                "flush_timeout_millis", 5_000
            )
        )


if __name__ == "__main__":
    raise SystemExit(main())
