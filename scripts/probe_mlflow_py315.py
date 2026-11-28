#!/usr/bin/env python3
"""
===============================================================================
Project : Python 3.15 Data Engineering Validation Suite
Author  : Dr. Ceasar Jackson Jr.
File    : scripts/probe_mlflow_py315.py

Purpose
-------
Run the MLflow functional probes that back the readiness evidence level
"Functional" for MLflow, against whichever interpreter executes this script.

The probes are the same four used for the October 2026 override runs: core
tracking (param, metric, dict artifact, SQL backend), scikit-learn model
log/load with prediction parity, dataset logging, and log_table. Running them
against a stock install (no dependency overrides) is what distinguishes a
supported configuration from the earlier `pyarrow>=26` workaround.

Everything MLflow writes (tracking database and artifacts) goes to a temporary
directory, and the process changes into it before MLflow is imported. MLflow's
default artifact root is ./mlruns relative to the working directory, and an
earlier probe run left an untracked mlruns/ directory in this repository
because it ran from the repo root.

Security
--------
Local-only. No network access, no credentials, no tracking server. Only
package versions, probe names and PASS/FAIL results are logged.

Usage
-----
    # In an isolated environment that has `mlflow` installed:
    uv venv .venv-mlflow --python 3.15
    uv pip install --python .venv-mlflow/bin/python mlflow
    uv pip check --python .venv-mlflow/bin/python
    .venv-mlflow/bin/python scripts/probe_mlflow_py315.py --expect-python 3.15.2
    .venv-mlflow/bin/python scripts/probe_mlflow_py315.py --json-out /tmp/mlflow.json

Exit Codes
----------
0   Every probe passed.
1   A probe failed, MLflow could not be imported, or the interpreter did not
    match --expect-python.
2   Invalid command-line usage.
130 User interrupted execution.

Compatibility Markers:
    Author: Dr. Ceasar Jackson Jr.
    Purpose: Run MLflow functional probes on the active interpreter with all
        MLflow state confined to a temporary directory.
    Validation: python -m py_compile scripts/probe_mlflow_py315.py;
        python -m pytest tests/test_probe_mlflow_py315.py -v
===============================================================================
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import sys
import tempfile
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
    "core_tracking_sqlite",
    "sklearn_log_load",
    "dataset_logging",
    "log_table",
)


def summarize(results: dict[str, str]) -> tuple[bool, list[str]]:
    """Return (all_passed, failed_probe_names) for a probe-result mapping.

    A probe that is missing from the mapping counts as a failure: an absent
    result is never evidence of a pass.
    """
    failed = [name for name in PROBE_NAMES if results.get(name) != "PASS"]
    return (not failed, failed)


def _run_probe(name: str, fn: Callable[[], None], results: dict[str, str]) -> None:
    """Run one probe, recording PASS or a truncated failure description."""
    try:
        fn()
    except Exception as exc:  # noqa: BLE001 - a probe must never abort the run
        # The message is truncated so one huge traceback cannot flood the log.
        results[name] = f"FAIL: {type(exc).__name__}: {exc}"[:300]
        log.error("%s: %s", name, results[name])
    else:
        results[name] = "PASS"
        log.info("%s: PASS", name)


def run_probes(workdir: Path) -> dict[str, Any]:
    """Execute the four MLflow probes with all state under *workdir*."""
    # Change directory first: anything MLflow writes relative to the cwd (the
    # default ./mlruns artifact root) must land in the temp dir, not the repo.
    os.chdir(workdir)

    import mlflow  # noqa: PLC0415 - imported late so --help works without it
    import mlflow.sklearn  # noqa: PLC0415
    import numpy as np  # noqa: PLC0415
    import pandas as pd  # noqa: PLC0415
    import pyarrow  # noqa: PLC0415
    from sklearn.linear_model import LinearRegression  # noqa: PLC0415

    artifacts = workdir / "artifacts"
    artifacts.mkdir()
    mlflow.set_tracking_uri(f"sqlite:///{workdir}/mlflow.db")
    experiment_id = mlflow.create_experiment(
        "py315_probe", artifact_location=artifacts.as_uri()
    )

    results: dict[str, str] = {}

    def core_tracking() -> None:
        with mlflow.start_run(experiment_id=experiment_id) as run:
            mlflow.log_param("p", 1)
            mlflow.log_metric("m", 0.5)
            mlflow.log_dict({"a": 1}, "d.json")
            run_id = run.info.run_id
        data = mlflow.get_run(run_id).data
        assert data.params["p"] == "1", data.params
        assert data.metrics["m"] == 0.5, data.metrics

    def sklearn_log_load() -> None:
        x = np.arange(10).reshape(-1, 1)
        y = 2 * x.ravel() + 1
        model = LinearRegression().fit(x, y)
        with mlflow.start_run(experiment_id=experiment_id):
            info = mlflow.sklearn.log_model(model, name="model")
        loaded = mlflow.sklearn.load_model(info.model_uri)
        # Prediction parity, not just "it loaded": a silently broken
        # deserializer would still return an object.
        assert (loaded.predict(x) == model.predict(x)).all()

    def dataset_logging() -> None:
        frame = pd.DataFrame({"a": [1, 2], "b": [3.0, 4.0]})
        with mlflow.start_run(experiment_id=experiment_id):
            mlflow.log_input(mlflow.data.from_pandas(frame, name="d"), context="train")

    def log_table() -> None:
        with mlflow.start_run(experiment_id=experiment_id):
            mlflow.log_table({"x": [1, 2]}, "t.json")

    for name, fn in (
        ("core_tracking_sqlite", core_tracking),
        ("sklearn_log_load", sklearn_log_load),
        ("dataset_logging", dataset_logging),
        ("log_table", log_table),
    ):
        _run_probe(name, fn, results)

    return {
        "python": platform.python_version(),
        "platform": platform.platform(),
        "mlflow": mlflow.__version__,
        "pyarrow": pyarrow.__version__,
        "probes": results,
    }


def main(argv: list[str] | None = None) -> int:
    """Parse arguments, run the probes, print JSON, return the exit code."""
    parser = argparse.ArgumentParser(description="MLflow functional probes")
    parser.add_argument(
        "--expect-python",
        help="Fail unless the interpreter version starts with this (e.g. 3.15.2)",
    )
    parser.add_argument("--json-out", type=Path, help="Also write the result as JSON")
    args = parser.parse_args(argv)

    running = platform.python_version()
    if args.expect_python and not running.startswith(args.expect_python):
        log.error("Interpreter is %s, expected %s", running, args.expect_python)
        return 1

    try:
        with tempfile.TemporaryDirectory(prefix="mlflow315_") as tmp:
            report = run_probes(Path(tmp))
    except ImportError as exc:
        log.error("Cannot import a required package: %s", exc)
        return 1
    except KeyboardInterrupt:
        return 130

    ok, failed = summarize(report["probes"])
    report["all_passed"] = ok
    text = json.dumps(report, indent=2)
    print(text)
    if args.json_out:
        args.json_out.write_text(text + "\n", encoding="utf-8")
    if ok:
        log.info("All %d MLflow probes passed", len(PROBE_NAMES))
        return 0
    log.error("Failed probes: %s", ", ".join(failed))
    return 1


if __name__ == "__main__":
    sys.exit(main())
