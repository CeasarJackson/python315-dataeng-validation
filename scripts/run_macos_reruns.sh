#!/usr/bin/env bash
# =============================================================================
# Script: run_macos_reruns.sh
# Author: Dr. Ceasar Jackson Jr.
# Purpose: Re-run the MLflow and Airflow-services probes on the scored platform
#          (macOS arm64, CPython 3.15.x) and store each run as a dated evidence
#          transcript under docs/evidence/, printing its SHA-256.
#
# Why this exists:
#   The 2026-11-27 MLflow and Airflow results were produced on Linux aarch64,
#   so they cannot change a status on the macOS-scored manifest. This script
#   produces the same evidence on the right platform in one command, using
#   fresh throw-away virtual environments outside the repository.
#
# Security:
#   Installs only public packages (mlflow, apache-airflow) into temporary
#   venvs. Reads no credentials. The Airflow probe uses a test-only secret and
#   binds 127.0.0.1. Nothing is written to the repo except the two transcripts.
#
# Usage:
#   bash scripts/run_macos_reruns.sh
#   DRY_RUN=1 bash scripts/run_macos_reruns.sh
#   EXPECT_PYTHON=3.15.2 PYTHON_BIN=/opt/homebrew/bin/python3.15 \
#       bash scripts/run_macos_reruns.sh
#
# Environment:
#   PYTHON_BIN      Interpreter for the venvs (default: Homebrew python@3.15).
#   EXPECT_PYTHON   Required interpreter version prefix (default: 3.15.2).
#   EVIDENCE_DIR    Where transcripts go (default: docs/evidence).
#   ALLOW_NON_MACOS Set to 1 only to test this script's logic off-platform; the
#                   transcripts then say so and are NOT scored-platform evidence.
#
# Exit Codes:
#   0   Both probes passed and both transcripts were written.
#   1   Prerequisite missing, wrong platform or interpreter, or a probe failed.
#   2   Invalid command-line usage.
#   130 User interrupted execution.
#
# Validation: bash -n scripts/run_macos_reruns.sh;
#   DRY_RUN=1 bash scripts/run_macos_reruns.sh
# =============================================================================
set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

if [[ $# -ne 0 ]]; then
    printf 'Usage: [DRY_RUN=1] bash %s   (configure via environment)\n' "$0" >&2
    exit 2
fi

EXPECT_PYTHON="${EXPECT_PYTHON:-3.15.2}"
EVIDENCE_DIR="${EVIDENCE_DIR:-${PROJECT_ROOT}/docs/evidence}"
STAMP="$(date +%Y-%m-%d)"
# A same-day rerun must never overwrite an earlier transcript: those files are
# hash-pinned in docs/*.md and cited as evidence. Add a time suffix on collision.
uniq() { local p="$1"; [[ -e "$p" ]] && p="${p%.txt}_$(date +%H%M%S).txt"; printf '%s' "$p"; }
PLATFORM_TAG="macos_arm64"

log() { printf '[%s] %s\n' "$1" "${*:2}"; }
fail() { log FAIL "$*"; exit 1; }
trap 'log WARN "interrupted"; exit 130' INT TERM

# --- Prerequisites: fail early, say how to fix ------------------------------
command -v uv >/dev/null || fail "uv not found; install it: brew install uv"

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    if [[ "${ALLOW_NON_MACOS:-0}" != "1" ]]; then
        fail "this evidence is for macOS arm64; got $(uname -s)/$(uname -m). Run it on the MacBook."
    fi
    PLATFORM_TAG="NOT_SCORED_PLATFORM_$(uname -s)_$(uname -m)"
    log WARN "ALLOW_NON_MACOS=1: transcripts will be tagged ${PLATFORM_TAG}"
fi

if [[ -z "${PYTHON_BIN:-}" ]]; then
    command -v brew >/dev/null || fail "brew not found; set PYTHON_BIN to a CPython ${EXPECT_PYTHON} interpreter"
    PYTHON_BIN="$(brew --prefix python@3.15)/bin/python3.15"
fi
[[ -x "${PYTHON_BIN}" ]] || fail "interpreter not executable: ${PYTHON_BIN} (brew install python@3.15)"
RUNNING="$("${PYTHON_BIN}" -c 'import platform;print(platform.python_version())')"
[[ "${RUNNING}" == "${EXPECT_PYTHON}"* ]] || fail "interpreter is ${RUNNING}, expected ${EXPECT_PYTHON}; set EXPECT_PYTHON if you intend to test another release"
[[ -f "${SCRIPT_DIR}/probe_mlflow_py315.py" && -f "${SCRIPT_DIR}/probe_airflow_services_py315.sh" ]] \
    || fail "probe scripts missing from ${SCRIPT_DIR}"

[[ -f "${SCRIPT_DIR}/probe_mlflow_server_py315.py" && -f "${SCRIPT_DIR}/probe_airflow_triggerer_py315.sh" ]] \
    || fail "server/triggerer probe scripts missing from ${SCRIPT_DIR}"

MLFLOW_OUT="$(uniq "${EVIDENCE_DIR}/mlflow_py${RUNNING}_${PLATFORM_TAG}_${STAMP}.txt")"
MLFLOW_SRV_OUT="$(uniq "${EVIDENCE_DIR}/mlflow_server_py${RUNNING}_${PLATFORM_TAG}_${STAMP}.txt")"
AIRFLOW_TRG_OUT="$(uniq "${EVIDENCE_DIR}/airflow_triggerer_py${RUNNING}_${PLATFORM_TAG}_${STAMP}.txt")"
AIRFLOW_OUT="$(uniq "${EVIDENCE_DIR}/airflow_services_py${RUNNING}_${PLATFORM_TAG}_${STAMP}.txt")"

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    log INFO "DRY_RUN: interpreter ${PYTHON_BIN} (${RUNNING}), platform tag ${PLATFORM_TAG}"
    log INFO "DRY_RUN: would write ${MLFLOW_OUT}"
    log INFO "DRY_RUN: would write ${AIRFLOW_OUT}"
    log INFO "DRY_RUN: would write ${MLFLOW_SRV_OUT}"
    log INFO "DRY_RUN: would write ${AIRFLOW_TRG_OUT}"
    exit 0
fi

WORK="$(mktemp -d -t py315reruns.XXXXXX)"
trap 'rm -rf "${WORK}"' EXIT
mkdir -p "${EVIDENCE_DIR}"

header() { # $1 = title
    printf '# %s\n# Run: %s | %s | CPython %s\n# uname: %s\n' \
        "$1" "$(date '+%Y-%m-%d %H:%M:%S %Z')" "${PLATFORM_TAG}" "${RUNNING}" "$(uname -a)"
    command -v sw_vers >/dev/null && printf '# sw_vers: %s\n' "$(sw_vers | tr '\n' ' ')"
    return 0
}

rc_all=0

# --- MLflow: stock install, no overrides --------------------------------------
log INFO "MLflow: fresh venv, stock install"
# A subshell (not a brace group) so `exit` ends only this block. `status` is
# folded in explicitly because errexit is suspended inside an `&&`/`||` list,
# and a failed integrity check must still fail the run.
(
    status=0
    header "MLflow stock-install validation (no overrides) — scripts/probe_mlflow_py315.py"
    uv venv -q --python "${PYTHON_BIN}" "${WORK}/mlflow" || status=1
    uv pip install --python "${WORK}/mlflow/bin/python" mlflow 2>&1 | grep -v '^Downloading\|^ Downloaded'
    [[ "${PIPESTATUS[0]}" == "0" ]] || status=1
    printf '## uv pip check\n'
    uv pip check --python "${WORK}/mlflow/bin/python" 2>&1 || status=1
    printf '## probe\n'
    # cwd is a temp dir so MLflow's default ./mlruns can never land in the repo.
    (cd "${WORK}" && "${WORK}/mlflow/bin/python" "${SCRIPT_DIR}/probe_mlflow_py315.py" --expect-python "${EXPECT_PYTHON}") 2>&1 || status=1
    exit "${status}"
) >"${MLFLOW_OUT}" 2>&1 && mlflow_rc=0 || mlflow_rc=$?
printf '# exit: %s\n' "${mlflow_rc}" >>"${MLFLOW_OUT}"
[[ "${mlflow_rc}" == "0" ]] && log PASS "MLflow probes passed" || { log FAIL "MLflow run failed (exit ${mlflow_rc}); see ${MLFLOW_OUT}"; rc_all=1; }

# --- Airflow: persistent services ---------------------------------------------
log INFO "Airflow: fresh venv, scheduler + dag-processor + api-server"
(
    status=0
    header "Airflow persistent-service validation — scripts/probe_airflow_services_py315.sh"
    uv venv -q --python "${PYTHON_BIN}" "${WORK}/airflow" || status=1
    uv pip install --python "${WORK}/airflow/bin/python" apache-airflow 2>&1 | grep -v '^Downloading\|^ Downloaded' | tail -5
    [[ "${PIPESTATUS[0]}" == "0" ]] || status=1
    printf '## uv pip check\n'
    uv pip check --python "${WORK}/airflow/bin/python" 2>&1 || status=1
    printf '## probe\n'
    bash "${SCRIPT_DIR}/probe_airflow_services_py315.sh" "${WORK}/airflow" 2>&1 | cut -c1-600
    [[ "${PIPESTATUS[0]}" == "0" ]] || status=1
    exit "${status}"
) >"${AIRFLOW_OUT}" 2>&1 && airflow_rc=0 || airflow_rc=$?
printf '# exit: %s\n' "${airflow_rc}" >>"${AIRFLOW_OUT}"
[[ "${airflow_rc}" == "0" ]] && log PASS "Airflow service probe passed" || { log FAIL "Airflow run failed (exit ${airflow_rc}); see ${AIRFLOW_OUT}"; rc_all=1; }

# --- MLflow tracking server + model registry (reuses the MLflow venv) ---------
log INFO "MLflow: tracking server + model registry"
(
    status=0
    header "MLflow server and registry validation — scripts/probe_mlflow_server_py315.py"
    printf '## probe\n'
    (cd "${WORK}" && "${WORK}/mlflow/bin/python" "${SCRIPT_DIR}/probe_mlflow_server_py315.py" --expect-python "${EXPECT_PYTHON}") 2>&1 || status=1
    exit "${status}"
) >"${MLFLOW_SRV_OUT}" 2>&1 && mlsrv_rc=0 || mlsrv_rc=$?
printf '# exit: %s\n' "${mlsrv_rc}" >>"${MLFLOW_SRV_OUT}"
[[ "${mlsrv_rc}" == "0" ]] && log PASS "MLflow server probes passed" || { log FAIL "MLflow server run failed (exit ${mlsrv_rc}); see ${MLFLOW_SRV_OUT}"; rc_all=1; }

# --- Airflow triggerer (reuses the Airflow venv) -------------------------------
log INFO "Airflow: triggerer with a deferrable sensor"
(
    status=0
    header "Airflow triggerer validation — scripts/probe_airflow_triggerer_py315.sh"
    printf '## probe\n'
    bash "${SCRIPT_DIR}/probe_airflow_triggerer_py315.sh" "${WORK}/airflow" 2>&1 | cut -c1-600
    [[ "${PIPESTATUS[0]}" == "0" ]] || status=1
    exit "${status}"
) >"${AIRFLOW_TRG_OUT}" 2>&1 && airflow_trg_rc=0 || airflow_trg_rc=$?
printf '# exit: %s\n' "${airflow_trg_rc}" >>"${AIRFLOW_TRG_OUT}"
[[ "${airflow_trg_rc}" == "0" ]] && log PASS "Airflow triggerer probe passed" || { log FAIL "Airflow triggerer run failed (exit ${airflow_trg_rc}); see ${AIRFLOW_TRG_OUT}"; rc_all=1; }

# --- Integrity: print digests to record in docs/*.md --------------------------
log INFO "SHA-256 (record these in docs/POST_RELEASE_EVIDENCE_*.md):"
for f in "${MLFLOW_OUT}" "${AIRFLOW_OUT}" "${MLFLOW_SRV_OUT}" "${AIRFLOW_TRG_OUT}"; do
    printf '  %s  %s\n' "$(shasum -a 256 "${f}" | cut -d' ' -f1)" "$(basename "${f}")"
done
exit "${rc_all}"
