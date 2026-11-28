#!/usr/bin/env bash
# =============================================================================
# Script: probe_airflow_triggerer_py315.sh
# Author: Dr. Ceasar Jackson Jr.
# Purpose: Validate Apache Airflow's triggerer on the Python in an isolated
#          venv: a DAG with a deferrable sensor (TimeDeltaSensorAsync) must
#          defer, be resumed by the triggerer, and then run a downstream task.
#
# Why this exists:
#   scripts/probe_airflow_services_py315.sh covers the dag-processor, scheduler
#   and api-server but not the triggerer, which was a stated gap. A deferrable
#   task cannot finish without the triggerer, so reaching success proves it
#   ran the async trigger on this interpreter. The log must also show the task
#   deferred, otherwise the sensor may have completed without ever deferring.
#
# Security:
#   Uses a throw-away AIRFLOW_HOME under mktemp and a test-only JWT secret that
#   exists only for this process. Binds 127.0.0.1 only. Nothing is written to
#   the repository, and no real credential is read or logged.
#
# Usage:
#   uv venv .venv-airflow --python 3.15
#   uv pip install --python .venv-airflow/bin/python apache-airflow
#   bash scripts/probe_airflow_triggerer_py315.sh .venv-airflow
#   DRY_RUN=1 bash scripts/probe_airflow_triggerer_py315.sh .venv-airflow
#   AIRFLOW_PROBE_PORT=8099 bash scripts/probe_airflow_triggerer_py315.sh .venv-airflow
#
# Exit Codes:
#   0   DAG run reached state success and no service log holds a traceback.
#   1   Prerequisite missing, a service never became healthy, the run failed or
#       timed out, or a service log holds a traceback.
#   2   Invalid command-line usage.
#   130 User interrupted execution.
#
# Not covered: executors other than the default, providers beyond the bundled
#   standard provider, deployments and persistent (non-temporary) databases.
#
# Validation: bash -n scripts/probe_airflow_triggerer_py315.sh;
#   bash scripts/probe_airflow_triggerer_py315.sh --help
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
PORT="${AIRFLOW_PROBE_PORT:-8081}"
DAG_ID="py315_triggerer_validation"
BIN="${VENV}/bin"
ROOT_URL="http://127.0.0.1:${PORT}"

log()  { printf '[%s] %s\n' "$1" "${*:2}"; }

# Fail early, with the fix in the message, rather than midway through a run.
[[ -x "${BIN}/airflow" ]] || { log FAIL "no airflow in ${BIN}; run: uv pip install --python ${BIN}/python apache-airflow"; exit 1; }
command -v curl >/dev/null || { log FAIL "curl is required for the health check"; exit 1; }

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    log INFO "DRY_RUN: would run dag-processor, scheduler, triggerer and api-server (port ${PORT}) from ${VENV}"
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
from datetime import timedelta

from airflow.providers.standard.sensors.time_delta import TimeDeltaSensorAsync
from airflow.sdk import dag, task


@dag(schedule=None, catchup=False, dag_id="py315_triggerer_validation")
def d():
    # Async sensor: defers to the triggerer, which resumes it after the delta.
    wait = TimeDeltaSensorAsync(task_id="wait", delta=timedelta(seconds=8))

    @task
    def after():
        # The printed interpreter version is the evidence that the resumed
        # task ran under the Python being validated.
        print("TASK_PYTHON", sys.version.split()[0], "RESUMED_AFTER_DEFER")

    wait >> after()


d()
PYEOF

log INFO "python: $("${BIN}/python" -c 'import sys,airflow;print(sys.version.split()[0],"airflow",airflow.__version__)')"
"${BIN}/airflow" db migrate >/dev/null 2>&1 || { log FAIL "airflow db migrate failed"; exit 1; }

for svc in dag-processor scheduler triggerer api-server; do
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
# Success alone is not enough: require evidence the task really deferred (the
# task runner logs this exact phrase) and that the triggerer reported healthy.
# A grep for the word "trigger" would match the DAG's own name and file path.
if grep -rqh "Pausing task as DEFERRED" "${AIRFLOW_HOME}/logs" 2>/dev/null; then
    log PASS "task log shows the sensor deferred to the triggerer"
else
    log FAIL "no 'Pausing task as DEFERRED' in task logs"
    rc=1
fi
# Re-poll: the first health response can predate the triggerer's first heartbeat.
curl -sf "${ROOT_URL}/api/v2/monitor/health" >"${WORK}/health.json" 2>/dev/null || true
if grep -q '"triggerer":{"status":"healthy"' "${WORK}/health.json" 2>/dev/null; then
    log PASS "api-server reports the triggerer healthy"
else
    log FAIL "api-server did not report the triggerer healthy"
    rc=1
fi
if grep -il "traceback" "${AIRFLOW_HOME}"/*.log >/dev/null 2>&1; then
    log FAIL "traceback found in: $(grep -il traceback "${AIRFLOW_HOME}"/*.log | xargs -n1 basename | tr '\n' ' ')"
    rc=1
fi
[[ "${rc}" == "0" ]] && log PASS "triggerer resumed ${DAG_ID} to success; no tracebacks in service logs"
exit "${rc}"
