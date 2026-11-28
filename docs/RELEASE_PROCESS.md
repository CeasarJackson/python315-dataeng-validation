# Python 3.15 Data Engineering Validation Lab Release Process

## Purpose

This runbook defines the standard release workflow for the Python 3.15 Data Engineering Validation Lab.

## Release Rules

1. Release archives must be version-matched.
2. Release archives must be built from Git HEAD using scripts/release.sh.
3. Exploded release folders should not be tracked.
4. The release tag should point to the final release commit.
5. GitHub release assets must match the release version.

## Standard Release Flow

Replace vX.Y.Z with the target version.

```bash
cd ~/Projects/python315_test || return 1

PYTHON_BIN="$PWD/.venv3152/bin/python"

"$PYTHON_BIN" --version || return 1
"$PYTHON_BIN" -m pytest -q || return 1
uv pip check --python "$PYTHON_BIN" || return 1
bash -n scripts/release.sh || return 1

# Commit documentation before building the archive.
git add RELEASE_NOTES_vX.Y.Z.md docs/RELEASE_PROCESS.md releases/README.md
git diff --cached --check || return 1
git commit -m "docs: prepare vX.Y.Z release documentation" || return 1

# The builder requires a clean working tree.
[[ -z "$(git status --porcelain)" ]] || return 1

# Dry run without creating artifacts.
PYTHON_BIN="$PYTHON_BIN" bash scripts/release.sh \
    vX.Y.Z --python-release 3.15.2 --dry-run || return 1

# Build once, from committed Git HEAD.
PYTHON_BIN="$PYTHON_BIN" bash scripts/release.sh \
    vX.Y.Z --python-release 3.15.2 || return 1

# Verify archive integrity before staging.
(cd releases && shasum -a 256 -c \
    python315-dataeng-validation-vX.Y.Z.zip.sha256) || return 1
git add -f releases/python315-dataeng-validation-vX.Y.Z.zip releases/python315-dataeng-validation-vX.Y.Z.zip.sha256
git commit -m "chore: add vX.Y.Z packaged release archive"
git push origin main
git tag -a vX.Y.Z -m "Python 3.15 data engineering validation vX.Y.Z"
git push origin vX.Y.Z
gh release create vX.Y.Z releases/python315-dataeng-validation-vX.Y.Z.zip releases/python315-dataeng-validation-vX.Y.Z.zip.sha256 --title "Python 3.15 Data Engineering Validation Lab vX.Y.Z" --notes-file RELEASE_NOTES_vX.Y.Z.md
```

## Official Readiness Artifacts for a New Python Release

`scripts/generate_report.py` and `scripts/ingest_evidence.py` do different jobs.
Using the first where the second is needed produces a score that looks official
but understates or misstates the evidence.

| Step | Tool | Produces | Is it the official score? |
|---|---|---|---|
| 1. Baseline | `scripts/generate_report.py --release X` | `manifest.json`, `compatibility_report.md` | No. Probe-only. |
| 2. Freeze | Rename the baseline to `manifest.baseline.json` | A frozen copy of the original (3.15.1 is hash-pinned by a test) | No. |
| 3. Evidence | Write `evidence.json` by hand from executed runs | Status, version, evidence level and reason per package | Input only. |
| 4. Reconcile | `scripts/ingest_evidence.py --release X` | `manifest.reconciled.json`, comparison | Candidate. |
| 5. Promote and sync | Promote after review, then `tools/sync_readiness.py` | Official `manifest.json` and readiness documents | Yes, labelled PROVISIONAL until released. |

Why the generator's number is a baseline and never the final score:

- It probes only the interpreter that runs it, by importing packages. Packages
  validated in separate isolated environments (Prefect, MLflow, PySpark,
  Airflow) are invisible to it, so they show as SKIP or BLOCKED.
- An import or DAG-construction check counts as PASS in the generator, which is
  below the repository's Functional standard (a workload that actually ran).
- A `uv pip check` violation is mapped to INCOMPAT. An MLflow install that needs
  a dependency override would be misreported as incompatible instead of blocked.
- PySpark is probed through a Docker image. `DOCKER_IMAGE_PYTHON` in the
  generator records which Python each image really runs, so a `py314` image can
  never be recorded as 3.15 evidence.

The generator already refuses to write into any existing report directory, so it
cannot overwrite a reconciled release. Do not work around that refusal.

Evidence standard (see `docs/POST_RELEASE_EVIDENCE_2026-11-27.md` for an example):

- Record the platform. Evidence from another platform is recorded at its true
  level and does not change a status on the scored platform.
- Store each transcript under `docs/evidence/` and record its SHA-256 in a
  `docs/*.md` file. `tests/test_evidence_integrity.py` enforces this.
- Run MLflow and similar tools from a temporary directory, never the repository
  root. `scripts/probe_mlflow_py315.py` does this; `mlruns/` is also ignored.

## Final Validation

```bash
gh release view vX.Y.Z --json tagName,name,isDraft,isPrerelease,url,assets --jq '{tagName,name,isDraft,isPrerelease,url,assets:[.assets[].name]}'
(cd releases && shasum -a 256 -c python315-dataeng-validation-vX.Y.Z.zip.sha256)
python -m pytest -q
git status --short
git log --oneline --decorate -8
```
