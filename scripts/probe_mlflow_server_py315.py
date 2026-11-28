#!/usr/bin/env python3
"""
===============================================================================
Project : Python 3.15 Data Engineering Validation Suite
Author  : Dr. Ceasar Jackson Jr.
File    : scripts/probe_mlflow_server_py315.py

Purpose
-------
Exercise a real MLflow tracking server and model registry on the interpreter
that runs this script. scripts/probe_mlflow_py315.py only uses a local SQLite
store with no server, so the HTTP server process, the artifact proxy and the
model registry were an untested gap in the MLflow evidence.

The script starts `python -m mlflow server` on 127.0.0.1 with a temporary
SQLite backend and artifact directory, waits for /health, then runs four
probes through the HTTP client: server_health, remote_tracking (params,
metrics and an artifact uploaded through the server's artifact proxy),
model_registry (log a scikit-learn model, register it, set an alias, load it
back through models:/ and check prediction parity) and search_runs.

Security
--------
Binds 127.0.0.1 only, on a throw-away port, with state under a temporary
directory that is removed on exit. No credentials are read or logged, and the
server is always terminated, including on error or interrupt.

Usage
-----
    uv venv .venv-mlflow --python 3.15
    uv pip install --python .venv-mlflow/bin/python mlflow
    .venv-mlflow/bin/python scripts/probe_mlflow_server_py315.py --expect-python 3.15.2
    .venv-mlflow/bin/python scripts/probe_mlflow_server_py315.py --port 5055 --json-out /tmp/srv.json

Exit Codes
----------
0   Every probe passed.
1   A probe failed, the server never became healthy, MLflow could not be
    imported, or the interpreter did not match --expect-python.
2   Invalid command-line usage.
130 User interrupted execution.

Compatibility Markers:
    Author: Dr. Ceasar Jackson Jr.
    Purpose: Run MLflow tracking-server and model-registry probes on the
        active interpreter with all state confined to a temporary directory.
    Validation: python -m py_compile scripts/probe_mlflow_server_py315.py;
        python -m pytest tests/test_probe_mlflow_server_py315.py -v
===============================================================================
"""

from __future__ import annotations

import argparse
import json
import platform
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from pathlib import Path
from typing import Any

# ---------------------------------------------------------------------------
# Bootstrap path
# ---------------------------------------------------------------------------
sys.path.insert(0, str(Path(__file__).resolve().parent))

from logger import get_logger  # noqa: E402

log = get_logger(__name__)

PROBE_NAMES = (
    "server_health",
    "remote_tracking",
    "model_registry",
    "search_runs",
)
HEALTH_TIMEOUT_S = 90


def summarize(results: dict[str, str]) -> tuple[bool, list[str]]:
    """Return (all_passed, failed_probe_names); a missing probe is a failure."""
    failed = [name for name in PROBE_NAMES if results.get(name) != "PASS"]
    return (not failed, failed)


def free_port() -> int:
    """Ask the OS for an unused loopback port.

    There is a small window between closing this socket and the server binding
    it; that is acceptable for a local validation script and avoids a fixed
    port colliding with a developer's own MLflow server on 5000.
    """
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def _run_probe(name: str, fn: Callable[[], None], results: dict[str, str]) -> None:
    """Run one probe, recording PASS or a truncated failure description."""
    try:
        fn()
    except Exception as exc:  # noqa: BLE001 - a probe must never abort the run
        results[name] = f"FAIL: {type(exc).__name__}: {exc}"[:300]
        log.error("%s: %s", name, results[name])
    else:
        results[name] = "PASS"
        log.info("%s: PASS", name)


def wait_healthy(url: str, proc: subprocess.Popen[bytes]) -> None:
    """Poll /health until it answers 200, the server dies, or time runs out."""
    deadline = time.monotonic() + HEALTH_TIMEOUT_S
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"server exited early with code {proc.returncode}")
        try:
            with urllib.request.urlopen(
                f"{url}/health", timeout=3
            ) as resp:  # noqa: S310
                if resp.status == 200:
                    return
        except (urllib.error.URLError, OSError):
            pass
        time.sleep(1)
    raise TimeoutError(f"server not healthy within {HEALTH_TIMEOUT_S}s")


def run_probes(url: str, workdir: Path) -> dict[str, Any]:
    """Run the probes against the server at *url*; state lives in *workdir*."""
    import mlflow
    import numpy as np
    from mlflow import MlflowClient
    from sklearn.linear_model import LinearRegression

    mlflow.set_tracking_uri(url)
    mlflow.set_registry_uri(url)
    client = MlflowClient(tracking_uri=url, registry_uri=url)
    results: dict[str, str] = {}
    state: dict[str, Any] = {}

    def server_health() -> None:
        with urllib.request.urlopen(f"{url}/health", timeout=5) as resp:  # noqa: S310
            body = resp.read().decode().strip()
        assert resp.status == 200 and body == "OK", f"unexpected health: {body!r}"

    def remote_tracking() -> None:
        exp_id = client.create_experiment("py315_server_probe")
        state["exp_id"] = exp_id
        with mlflow.start_run(experiment_id=exp_id) as run:
            mlflow.log_param("alpha", 0.5)
            mlflow.log_metric("rmse", 1.25)
            # log_dict goes through the server's artifact proxy, which is the
            # path a real remote deployment uses.
            mlflow.log_dict({"probe": "ok"}, "probe.json")
            state["run_id"] = run.info.run_id
        got = client.get_run(state["run_id"])
        assert got.data.params["alpha"] == "0.5"
        assert got.data.metrics["rmse"] == 1.25
        arts = [a.path for a in client.list_artifacts(state["run_id"])]
        assert "probe.json" in arts, f"artifact missing: {arts}"

    def model_registry() -> None:
        x = np.arange(20, dtype=float).reshape(-1, 1)
        y = 3.0 * x.ravel() + 1.0
        model = LinearRegression().fit(x, y)
        expected = model.predict(x[:5])
        with mlflow.start_run(experiment_id=state["exp_id"]):
            info = mlflow.sklearn.log_model(model, name="model")
        name = "py315_server_probe_model"
        mv = mlflow.register_model(info.model_uri, name)
        client.set_registered_model_alias(name, "champion", mv.version)
        resolved = client.get_model_version_by_alias(name, "champion")
        assert str(resolved.version) == str(mv.version)
        loaded = mlflow.sklearn.load_model(f"models:/{name}@champion")
        got = loaded.predict(x[:5])
        assert np.allclose(got, expected), "registry round-trip changed predictions"

    def search_runs() -> None:
        runs = client.search_runs([state["exp_id"]])
        assert len(runs) >= 2, f"expected >=2 runs, saw {len(runs)}"
        models = client.search_registered_models()
        assert any(m.name == "py315_server_probe_model" for m in models)

    _run_probe("server_health", server_health, results)
    _run_probe("remote_tracking", remote_tracking, results)
    _run_probe("model_registry", model_registry, results)
    _run_probe("search_runs", search_runs, results)
    return {
        "python": platform.python_version(),
        "mlflow": mlflow.__version__,
        "probes": results,
    }


def main(argv: list[str] | None = None) -> int:
    """Start the server, run the probes, always stop the server."""
    parser = argparse.ArgumentParser(description="MLflow server and registry probes")
    parser.add_argument(
        "--expect-python", help="Fail unless the interpreter starts with this"
    )
    parser.add_argument("--port", type=int, help="Loopback port (default: a free one)")
    parser.add_argument("--json-out", type=Path, help="Also write the result as JSON")
    args = parser.parse_args(argv)

    running = platform.python_version()
    if args.expect_python and not running.startswith(args.expect_python):
        log.error("Interpreter is %s, expected %s", running, args.expect_python)
        return 1

    port = args.port or free_port()
    url = f"http://127.0.0.1:{port}"
    proc: subprocess.Popen[bytes] | None = None
    try:
        with tempfile.TemporaryDirectory(prefix="mlflowsrv315_") as tmp:
            work = Path(tmp)
            # Start the server from the temp dir so any relative default
            # (./mlruns) lands there, not in the repository.
            cmd = [
                sys.executable, "-m", "mlflow", "server",
                "--host", "127.0.0.1", "--port", str(port),
                "--backend-store-uri", f"sqlite:///{work / 'mlflow.db'}",
                "--artifacts-destination", str(work / "artifacts"),
                "--serve-artifacts",
            ]  # fmt: skip
            log.info("starting server on %s", url)
            server_log = (work / "server.log").open("wb")
            proc = subprocess.Popen(  # noqa: S603
                cmd, cwd=work, stdout=server_log, stderr=subprocess.STDOUT
            )
            try:
                wait_healthy(url, proc)
            except (RuntimeError, TimeoutError) as exc:
                log.error("%s", exc)
                tail = (work / "server.log").read_text(errors="replace")[-600:]
                log.error("server log tail: %s", tail)
                return 1
            report = run_probes(url, work)
            report["server_traceback"] = "Traceback" in (work / "server.log").read_text(
                errors="replace"
            )
    except ImportError as exc:
        log.error("Cannot import a required package: %s", exc)
        return 1
    except KeyboardInterrupt:
        return 130
    finally:
        # Always stop the server: a leaked process keeps the port and the
        # (already deleted) temp directory open.
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()

    ok, failed = summarize(report["probes"])
    if report["server_traceback"]:
        ok = False
        failed.append("server_log_traceback")
    report["all_passed"] = ok
    text = json.dumps(report, indent=2)
    print(text)
    if args.json_out:
        args.json_out.write_text(text + "\n", encoding="utf-8")
    if ok:
        log.info("All %d MLflow server probes passed", len(PROBE_NAMES))
        return 0
    log.error("Failed: %s", ", ".join(failed))
    return 1


if __name__ == "__main__":
    sys.exit(main())
