#!/usr/bin/env python3
"""
===============================================================================
Project : Python 3.15 Data Engineering Validation Suite
Author  : Dr. Ceasar Jackson Jr.
File    : tests/test_probe_mlflow_server_py315.py

Purpose
-------
Guard the MLflow server probe and the Airflow probe scripts without starting
any server: result summarising, the interpreter guard, and the two properties
that silently broke evidence before (a port option that never reached the
api-server, and a triggerer probe that did not start the triggerer).

Compatibility Markers:
    Author: Dr. Ceasar Jackson Jr.
    Purpose: Offline guards for the MLflow server and Airflow probe scripts.
    Validation: python -m pytest tests/test_probe_mlflow_server_py315.py -v
===============================================================================
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import probe_mlflow_server_py315 as probe  # noqa: E402


def test_summarize_all_pass() -> None:
    ok, failed = probe.summarize({n: "PASS" for n in probe.PROBE_NAMES})
    assert ok and failed == []


def test_summarize_missing_probe_is_a_failure() -> None:
    results = {n: "PASS" for n in probe.PROBE_NAMES}
    del results["model_registry"]
    ok, failed = probe.summarize(results)
    assert not ok and failed == ["model_registry"]


def test_summarize_failed_probe_is_reported() -> None:
    results = {n: "PASS" for n in probe.PROBE_NAMES}
    results["search_runs"] = "FAIL: boom"
    assert probe.summarize(results) == (False, ["search_runs"])


def test_interpreter_guard_rejects_wrong_version() -> None:
    # Must fail before any server is started.
    assert probe.main(["--expect-python", "0.0"]) == 1


def test_free_port_is_a_usable_loopback_port() -> None:
    port = probe.free_port()
    assert 1024 <= port <= 65535


@pytest.mark.parametrize(
    "script",
    ["probe_airflow_services_py315.sh", "probe_airflow_triggerer_py315.sh"],
)
def test_airflow_probes_pass_port_to_api_server(script: str) -> None:
    text = (ROOT / "scripts" / script).read_text(encoding="utf-8")
    assert '--port "${PORT}"' in text, "AIRFLOW_PROBE_PORT must reach the api-server"


def test_triggerer_probe_starts_the_triggerer_and_checks_deferral() -> None:
    text = (ROOT / "scripts" / "probe_airflow_triggerer_py315.sh").read_text(
        encoding="utf-8"
    )
    assert "dag-processor scheduler triggerer api-server" in text
    assert "Pausing task as DEFERRED" in text


@pytest.mark.parametrize(
    "script",
    [
        "probe_mlflow_server_py315.py",
        "probe_airflow_triggerer_py315.sh",
        "run_macos_reruns.sh",
    ],
)
def test_probe_scripts_are_executable(script: str) -> None:
    assert os.access(ROOT / "scripts" / script, os.X_OK)
