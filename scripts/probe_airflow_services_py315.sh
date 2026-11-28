#!/usr/bin/env bash
# =============================================================================
# Script: probe_airflow_services_py315.sh
# Author: Dr. Ceasar Jackson Jr.
# Purpose: Validate Apache Airflow's persistent services (dag-processor,
#          scheduler, api-server) on the Python in an isolated venv by running
#          a two-task DAG through the scheduler, not `airflow dags test`.
#
# Why this exists:
#   `airflow dags test` executes tasks in-process, so it never exercises the
#   scheduler, the dag-processor or the api-server's execution API. Those are
#   what a real deployment runs, and they were the stated gap in the 94%
#   readiness evidence.
#
# Security:
#   Uses a throw-away AIRFLOW_HOME under mktemp and a test-only JWT secret that
#   exists only for this process. Binds 127.0.0.1 only. Nothing is written to
#   the repository, and no real credential is read or logged.
#
# Usage:
#   uv venv .venv-airflow --python 3.15
#   uv pip install --python .venv-airflow/bin/python apache-airflow
#   bash scripts/probe_airflow_services_py315.sh .venv-airflow
#   DRY_RUN=1 bash scripts/probe_airflow_services_py315.sh .venv-airflow
#   AIRFLOW_PROBE_PORT=8099 bash scripts/probe_airflow_services_py315.sh .venv-airflow
#
# Exit Codes:
#   0   DAG run reached state success and no service log holds a traceback.
#   1   Prerequisite missing, a service never became healthy, the run failed or
#       timed out, or a service log holds a traceback.
#   2   Invalid command-line usage.
#   130 User interrupted execution.
#
# Not covered: the triggerer, executors other than the default, providers,
#   deployments and persistent (non-temporary) metadata databases.
#
# Validation: bash -n scripts/probe_airflow_services_py315.sh;
#   bash scripts/probe_airflow_services_py315.sh --help
# =============================================================================
set -Eeuo pipefail
IFS=$'\n\t'

usage() {
    printf 'Usage: %s <airflow-venv-dir>   (DRY_RUN=1 to print the plan only)\n' "$0"
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi
if [[ $# -ne 1 ]]; then
    usage >&2
    exit 2
fi

# Resolve to an absolute path: a relative venv path makes the interpreter warn
# about an unexpected sys.prefix and breaks once the script changes directory.
[[ -d "$1" ]] || { printf '[FAIL] venv directory not found: %s\n' "$1" >&2; exit 1; }
VENV="$(cd -- "$1" && pwd)"
PORT="${AIRFLOW_PROBE_PORT:-8080}"
DAG_ID="py315_service_validation"
BIN="${VENV}/bin"
ROOT_URL="http://127.0.0.1:${PORT}"

log()  { printf '[%s] %s\n' "$1" "${*:2}"; }

# Fail early, with the fix in the message, rather than midway through a run.
[[ -x "${BIN}/airflow" ]] || { log FAIL "no airflow in ${BIN}; run: uv pip install --python ${BIN}/python apache-airflow"; exit 1; }
command -v curl >/dev/null || { log FAIL "curl is required for the health check"; exit 1; }

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    log INFO "DRY_RUN: would run dag-processor, scheduler and api-server (port ${PORT}) from ${VENV}"
    log INFO "DRY_RUN: would trigger ${DAG_ID} and wait for state success; nothing is started"
    exit 0
fi

WORK="$(mktemp -d -t airflow315.XXXXXX)"
export AIRFLOW_HOME="${WORK}/home"
export AIRFLOW__CORE__LOAD_EXAMPLES=False
# Test-only secret for this process; never reuse a real one here.
export AIRFLOW__API_AUTH__JWT_SECRET="py315-validation-only-$$"
export AIRFLOW__CORE__EXECUTION_API_SERVER_URL="${ROOT_URL}/execution/"
mkdir -p "${AIRFLOW_HOME}/dags"

PIDS=()
cleanup() {
    local pid
    for pid in "${PIDS[@]:-}"; do
        [[ -n "${pid}" ]] && kill "${pid}" 2>/dev/null || true
    done
    sleep 1
    rm -rf "${WORK}"
}
trap cleanup EXIT
trap 'log WARN "interrupted"; exit 130' INT TERM

cat > "${AIRFLOW_HOME}/dags/${DAG_ID}.py" <<'PYEOF'
import sys

from airflow.sdk import dag, task


@dag(schedule=None, catchup=False, dag_id="py315_service_validation")
def d():
    @task
    def extract():
        return [10, 20, 30]

    @task
    def transform(values):
        # The printed interpreter version is the evidence that the task ran
        # under the Python being validated.
        print("TASK_PYTHON", sys.version.split()[0], "SUM", sum(values))
        return sum(values)

    transform(extract())


d()
PYEOF

log INFO "python: $("${BIN}/python" -c 'import sys,airflow;print(sys.version.split()[0],"airflow",airflow.__version__)')"
"${BIN}/airflow" db migrate >/dev/null 2>&1 || { log FAIL "airflow db migrate failed"; exit 1; }

for svc in dag-processor scheduler api-server; do
    # The api-server listens on 8080 unless told otherwise, so AIRFLOW_PROBE_PORT
    # only takes effect if it is passed explicitly; otherwise the health check
    # polls a port nothing is listening on.
    extra=()
    [[ "${svc}" == "api-server" ]] && extra=(--port "${PORT}")
    "${BIN}/airflow" "${svc}" "${extra[@]}" >"${AIRFLOW_HOME}/${svc}.log" 2>&1 &
    PIDS+=("$!")
done

healthy=0
for _ in $(seq 1 40); do
    if curl -sf "${ROOT_URL}/api/v2/monitor/health" >"${WORK}/health.json"; then healthy=1; break; fi
    sleep 2
done
[[ "${healthy}" == "1" ]] || { log FAIL "api-server never became healthy on ${ROOT_URL}"; exit 1; }
log INFO "health: $(cat "${WORK}/health.json")"

registered=0
for _ in $(seq 1 30); do
    if "${BIN}/airflow" dags list 2>/dev/null | grep -q "${DAG_ID}"; then registered=1; break; fi
    sleep 3
done
[[ "${registered}" == "1" ]] || { log FAIL "dag-processor did not register ${DAG_ID}"; exit 1; }
log PASS "dag-processor registered ${DAG_ID}"

"${BIN}/airflow" dags unpause "${DAG_ID}" >/dev/null 2>&1
"${BIN}/airflow" dags trigger "${DAG_ID}" >/dev/null 2>&1

state=""
for _ in $(seq 1 40); do
    runs="$("${BIN}/airflow" dags list-runs "${DAG_ID}" 2>/dev/null || true)"
    if grep -q " success " <<<"${runs}"; then state="success"; break; fi
    if grep -q " failed " <<<"${runs}"; then state="failed"; break; fi
    sleep 3
done
log INFO "run state: ${state:-timeout}"

if grep -rqh "TASK_PYTHON" "${AIRFLOW_HOME}/logs" 2>/dev/null; then
    log INFO "$(grep -rh 'TASK_PYTHON' "${AIRFLOW_HOME}/logs" | head -1 | cut -c1-200)"
fi

rc=0
if [[ "${state}" != "success" ]]; then
    log FAIL "DAG run did not reach success"
    rc=1
fi
if grep -il "traceback" "${AIRFLOW_HOME}"/*.log >/dev/null 2>&1; then
    log FAIL "traceback found in: $(grep -il traceback "${AIRFLOW_HOME}"/*.log | xargs -n1 basename | tr '\n' ' ')"
    rc=1
fi
[[ "${rc}" == "0" ]] && log PASS "scheduler ran ${DAG_ID} to success; no tracebacks in service logs"
exit "${rc}"
