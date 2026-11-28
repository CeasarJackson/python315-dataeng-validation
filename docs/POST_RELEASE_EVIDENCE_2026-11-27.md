# Python 3.15.2 follow-up evidence checkpoint — 2026-11-27

Status: **97% PROVISIONAL (promoted 2026-11-28; was 94%).** MLflow and Airflow were re-run on the scored platform (macOS arm64) on 2026-11-28 and passed; see "macOS confirmation" below. The 3.15.2 manifest, readiness reports and PDF were then regenerated from evidence v2; see `reports/3.15.2/READINESS_RECONCILIATION_2026-11-28.md`. This checkpoint remains additive: it does not alter the published v2.2.1 archive or any earlier report.

## Platform caveat (read first)

The official readiness manifests describe **macOS arm64**. The runs below were executed in a **Linux aarch64** (glibc 2.35) workspace on **CPython 3.15.2**, because that is the only 3.15 interpreter reachable from the automation that produced them. They are real executions, but they are evidence about Linux, not about the platform the manifest scores. Under the repository's own rule (record evidence at its true level, never rewrite baselines), none of this changes a status until the macOS reruns below are done.

## macOS confirmation (2026-11-28) — scored platform

`scripts/run_macos_reruns.sh` was run in Terminal on the MacBook (macOS 27.2.1, build 26B131, arm64) with Homebrew CPython 3.15.2 and fresh temporary venvs outside the repository. Exit status 0 for both probes.

| Item | Result | Detail |
|---|---|---|
| MLflow 3.18.0, stock install | PASS | 88 packages, no overrides; `uv pip check` clean; PyArrow 26.0.1; 4/4 probes (core tracking on SQLite, scikit-learn log/load with prediction parity, dataset logging, `log_table`) |
| Airflow 3.4.0 persistent services | PASS | 133 packages; `uv pip check` clean; dag-processor, scheduler and api-server healthy; DAG run reached `success` via the scheduler; task ran on 3.15.2; no tracebacks in service logs |

- `mlflow_py3.15.2_macos_arm64_2026-11-28.txt`: `d96fecb9810041af8e2e9161686f0ee80c9eee00efa6cd00f4f52c17b9fdf118`
- `airflow_services_py3.15.2_macos_arm64_2026-11-28.txt`: `17a58826ed607f4a38673bbe98139948350c3fc36e3355517c7f91e9034f8be8`

Transcripts: [MLflow](evidence/mlflow_py3.15.2_macos_arm64_2026-11-28.txt), [Airflow](evidence/airflow_services_py3.15.2_macos_arm64_2026-11-28.txt). The digests were recomputed from the stored files and match the runner's output.

Scope is unchanged from the Linux run: the triggerer, other executors, providers, a tracking server or registry, and a persistent deployment were not exercised. MLflow was moved to PASS through `scripts/ingest_evidence.py` (evidence v2) on 2026-11-28, giving 97%.

## Results (Linux runs, 2026-11-27)

| Item | Result | Platform | Transcript |
|---|---|---|---|
| MLflow 3.18.0, stock install (no override, wheels only), `uv pip check` clean, 4/4 functional probes | PASS | Linux aarch64, CPython 3.15.2 | [mlflow transcript](evidence/mlflow_3.18.0_py3152_linux_2026-11-27.txt) |
| Airflow 3.4.0 persistent services: dag-processor + scheduler + api-server healthy; DAG run to `success` through the scheduler; task executed on 3.15.2; no tracebacks in service logs | PASS | Linux aarch64, CPython 3.15.2 | [airflow transcript](evidence/airflow_3.4.0_services_py3152_linux_2026-11-27.txt) |
| Ray 2.60.1: no cp315 wheel | BLOCKED (unchanged) | macOS arm64 target, via `scripts/check_cp315_wheels.py` | [wheel check](evidence/cp315_wheels_macos_arm64_2026-11-27.txt) |
| PyYAML 6.0.4: native cp315 macOS arm64 wheel now published | Root cause of old binary-only failures removed | macOS arm64 target | [wheel check](evidence/cp315_wheels_macos_arm64_2026-11-27.txt) |

Evidence file SHA256:

- `mlflow_3.18.0_py3152_linux_2026-11-27.txt`: `b7a666acd759a1e66bdc5bb7b8463b6286f496196e1cdce1e5f7240340bb17ef`
- `airflow_3.4.0_services_py3152_linux_2026-11-27.txt`: `9f496b94ed50dd0f1a2b929429963bd5858cd4d7c3d7a2928e8393f63eea8d91`
- `cp315_wheels_macos_arm64_2026-11-27.txt`: `d3a66921007e7b8a6a553da66d8e2997e49909d458045813ac3d2e090ecec28d`

## What changed upstream

- **MLflow.** 3.18.0 declares `pyarrow<27,>=4.0.0`. The blocker recorded for 3.17.2 was `pyarrow<26` combined with no cp315 wheel for PyArrow 25.x. PyArrow 26.x is now inside the declared range and has cp315 wheels (26.0.1 on macOS arm64). A stock install resolved 88 packages with PyArrow 26.0.1, pandas 3.1.1, NumPy 2.5.5 and PyYAML 6.0.4, with no overrides and no source builds. The `pyarrow>=26` override workaround is no longer needed.
- **Ray.** 2.60.1 publishes wheels for cp310 through cp314 only. Still BLOCKED. Source builds remain unevaluated.
- **PyYAML.** 6.0.4 has cp315 wheels. The earlier note that PyYAML 6.0.3 was sdist-only (the single root cause of the Airflow and LibCST binary-only failures) is now historical.
- **Airflow.** The newest release is 3.4.0; the manifest records 3.3.2. A fresh install is clean (133 packages, integrity check passes).

## Limits of this evidence

- Linux, not macOS. Not usable to change the macOS manifest.
- MLflow: tracking, scikit-learn log/load, dataset logging and `log_table` only. No tracking server, UI or model registry.
- Airflow: the triggerer was **not** run (health reported it down, as expected). One trivial DAG, default executor, temporary SQLite database, no providers, no deployment. The install transcript retains only its final lines.
- `scripts/check_cp315_wheels.py` was run under CPython 3.10's pip; its `apache-airflow` row (3.0.6) is a resolver artifact and is not the latest release.
- The Ray result is a wheel-availability check, not an install attempt.

## Effect on the score (applied 2026-11-28)

MLflow moved from BLOCKED to PASS: 16 PASS, 1 BLOCKED (Ray), 0 SKIP gives round(100 * 16.5 / 17) = **97%**. Airflow was already PASS; the service run raised the confidence of that status and the recorded version (3.3.2 to 3.4.0) but does not change the score. Holding MLflow at BLOCKED would reproduce 94%.

## Rerun on the scored platform (macOS arm64)

One command does both runs in fresh temporary venvs, writes two dated transcripts to `docs/evidence/`, and prints their SHA-256 values:

```bash
cd ~/Projects/python315_test || return 1
DRY_RUN=1 bash scripts/run_macos_reruns.sh   # preflight: platform, interpreter, output names
bash scripts/run_macos_reruns.sh             # the real run; exit 0 only if both probes pass
```

Record the printed digests in this document (`tests/test_evidence_integrity.py` fails until you do). The manual equivalent:

```bash
cd ~/Projects/python315_test || return 1

# MLflow: stock install, no overrides
uv venv .venv-mlflow --python "$(brew --prefix python@3.15)/bin/python3.15"
uv pip install --python .venv-mlflow/bin/python mlflow
uv pip check   --python .venv-mlflow/bin/python
.venv-mlflow/bin/python scripts/probe_mlflow_py315.py --expect-python 3.15.2

# Airflow: scheduler + dag-processor + api-server
uv venv .venv-airflow --python "$(brew --prefix python@3.15)/bin/python3.15"
uv pip install --python .venv-airflow/bin/python apache-airflow
bash scripts/probe_airflow_services_py315.sh .venv-airflow
```

Save each transcript under `docs/evidence/` with its SHA256 added to this document before any status is changed.
