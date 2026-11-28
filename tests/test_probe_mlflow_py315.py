#!/usr/bin/env python3
"""
===============================================================================
Project : Python 3.15 Data Engineering Validation Suite
Author  : Dr. Ceasar Jackson Jr.
File    : tests/test_probe_mlflow_py315.py

Purpose
-------
Pin the behavior of scripts/probe_mlflow_py315.py that can be verified without
MLflow installed: result summarisation (a missing probe is a failure, never a
pass), the interpreter guard, and the repository rule that keeps MLflow's
default ./mlruns artifact root out of version control.

The probes themselves need MLflow and run in an isolated environment, so they
are exercised by the script, not here.

Compatibility Markers:
    Author: Dr. Ceasar Jackson Jr.
    Purpose: Verify MLflow probe summarisation, the interpreter guard and the
        .gitignore rules for MLflow state.
    Validation: python -m pytest tests/test_probe_mlflow_py315.py -v
===============================================================================
"""

from __future__ import annotations

from pathlib import Path

import pytest

from scripts import probe_mlflow_py315 as probe

PROJECT_ROOT = Path(__file__).resolve().parent.parent


def _all_pass() -> dict[str, str]:
    return {name: "PASS" for name in probe.PROBE_NAMES}


def test_summarize_all_pass() -> None:
    assert probe.summarize(_all_pass()) == (True, [])


@pytest.mark.parametrize("name", probe.PROBE_NAMES)
def test_summarize_reports_a_failed_probe(name: str) -> None:
    results = _all_pass()
    results[name] = "FAIL: AssertionError: boom"
    assert probe.summarize(results) == (False, [name])


@pytest.mark.parametrize("name", probe.PROBE_NAMES)
def test_summarize_treats_a_missing_probe_as_failure(name: str) -> None:
    """An absent result is never evidence of a pass."""
    results = _all_pass()
    del results[name]
    assert probe.summarize(results) == (False, [name])


def test_summarize_empty_results_fail_every_probe() -> None:
    ok, failed = probe.summarize({})
    assert ok is False
    assert failed == list(probe.PROBE_NAMES)


def test_interpreter_guard_fails_before_importing_mlflow() -> None:
    """A wrong --expect-python must exit 1 without needing MLflow installed."""
    assert probe.main(["--expect-python", "0.0"]) == 1


def test_gitignore_excludes_mlflow_state() -> None:
    """MLflow's default artifact root is ./mlruns relative to the cwd."""
    lines = {
        line.strip()
        for line in (PROJECT_ROOT / ".gitignore")
        .read_text(encoding="utf-8")
        .splitlines()
    }
    for pattern in ("mlruns/", "mlartifacts/", "mlflow.db"):
        assert pattern in lines, f".gitignore lacks {pattern!r}"
