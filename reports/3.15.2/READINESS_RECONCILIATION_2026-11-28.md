# Python 3.15.2 — Readiness Reconciliation (v2)

**Author:** Dr. Ceasar Jackson Jr.
**Date:** 2026-11-28
**Platform:** macOS 27.2.1 arm64 (build 26B131)
**Python:** 3.15.2 (Homebrew `python@3.15`)
**Status:** PROVISIONAL — NOT AN OFFICIAL RELEASE SCORE
**Supersedes (does not replace):** READINESS_RECONCILIATION_2026-10-27.md (94%)

## 1. Summary

One package changes status. MLflow moves from BLOCKED to PASS because its
upstream pin no longer excludes a PyArrow that has a cp315 wheel. Airflow stays
PASS, with stronger evidence and a newer version.

| Status | 2026-10-27 | This revision |
|---|---:|---:|
| PASS | 15 | 16 |
| BLOCKED | 2 (mlflow, ray) | 1 (ray) |
| INCOMPAT / FAIL / SKIP | 0 | 0 |

The readiness percentage is computed by `scripts/ingest_evidence.py` from
`evidence.json` and recorded in `manifest.reconciled.json`. This revision gives
**97%** (previously 94%). The score is a weighted package-compatibility
indicator, not a measure of production readiness, security or performance.

## 2. What changed

| Package | Before | After | Why |
|---|---|---|---|
| mlflow | BLOCKED (Resolution) | PASS 3.18.0 (Functional) | 3.18.0 declares `pyarrow<27`; PyArrow 26.x has cp315 wheels. Stock install, no overrides, 88 packages, `uv pip check` clean, PyArrow 26.0.1. Four probes pass: SQLite tracking, scikit-learn log/load with prediction parity, dataset logging, `log_table`. |
| apache-airflow | PASS 3.3.2 (`dags test`, in-process) | PASS 3.4.0 (Functional) | 133 packages, `uv pip check` clean. dag-processor, scheduler and api-server healthy; a two-task DAG reached `success` through the scheduler; the task ran on 3.15.2; no tracebacks in service logs. |
| ray | BLOCKED | BLOCKED | Ray 2.60.1 still publishes cp310 to cp314 wheels only; source builds not evaluated. |

All other packages are unchanged from the 2026-10-27 reconciliation.

## 3. Evidence and integrity

Both runs came from `scripts/run_macos_reruns.sh` in fresh temporary venvs
outside the repository, on the scored platform.

- `docs/evidence/mlflow_py3.15.2_macos_arm64_2026-11-28.txt`
  sha256 `d96fecb9810041af8e2e9161686f0ee80c9eee00efa6cd00f4f52c17b9fdf118`
- `docs/evidence/airflow_services_py3.15.2_macos_arm64_2026-11-28.txt`
  sha256 `17a58826ed607f4a38673bbe98139948350c3fc36e3355517c7f91e9034f8be8`
- Linux aarch64 runs from 2026-11-27 gave the same results and are corroboration
  only (`docs/POST_RELEASE_EVIDENCE_2026-11-27.md`).
- Frozen baseline `manifest.baseline.json`:
  `b7e4668ed29cec839640243d69e34f88756b6e154f1f65832aa55f6feee6889a`
  (unchanged; baseline 88%).
- Previous evidence revision, preserved as `evidence.v1.json`:
  `04bae52bb4b1c411b0c1cdc5d167afb4e9c6b61f6adbfdf9367c2b3db7b25c7f`.
- The previous manifest was kept as `manifest.pre-promotion.<timestamp>.json`
  (git-ignored by pattern).

## 4. Limits

- MLflow: no tracking server, UI or model registry was exercised. A stock install
  with the default SQLite backend only.
- Airflow: the triggerer, executors other than the default, providers and a
  persistent (non-temporary) deployment were not tested.
- Top-level `platform` ("macOS 27.0.1 ARM64") and `test_date` (2026-10-27) in the
  manifest are carried over from the baseline run. The new evidence was gathered
  on macOS 27.2.1 on 2026-11-28; `reconciliation.evidence_date` records that.
  The fields `dependency_check`, `docker_image`, `environment_consistent` and
  `constraint_violations` also describe the baseline run and were not re-verified.
- The published v2.2.1 release archive contains the earlier 94% reports and is
  not altered by this revision.

## 5. Sensitivity

Holding MLflow at BLOCKED reproduces 94% (15 PASS, 2 BLOCKED). Treating Ray as
PASS is not supported by any evidence and would give 100%.

## 6. Recommended follow-up

1. Re-check Ray when a cp315 wheel appears (`scripts/check_cp315_wheels.py`).
2. Exercise the Airflow triggerer and a persistent deployment before any
   production claim.
3. Test the MLflow tracking server and model registry if those are in scope.
