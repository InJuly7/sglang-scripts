#!/bin/bash
set -euo pipefail

export NO_PROXY="*" no_proxy="*"
export PYTHONUNBUFFERED=1

ROUTER_IP="${ROUTER_IP:-10.41.101.164}"
ROUTER_PORT="${ROUTER_PORT:-30033}"
PREFILL_IP="${PREFILL_IP:-10.41.101.164}"
DECODE_IP="${DECODE_IP:-10.41.103.4}"
PREFILL_PORT="${PREFILL_PORT:-30032}"
DECODE_PORT="${DECODE_PORT:-30032}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8199}"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
LOG_ARGS=(--task route --name route)
if [[ -n "${LOG_DIR:-}" ]]; then
    LOG_ARGS+=(--directory "${LOG_DIR}")
fi
LOG_FILE="$(python3 "${PROJECT_DIR}/tools/log_paths.py" "${LOG_ARGS[@]}")"
echo "Log file: ${LOG_FILE}"

sglang-router launch \
  --host "${ROUTER_IP}" \
  --prometheus-port 29001 \
  --port "${ROUTER_PORT}" \
  --pd-disaggregation \
  --prefill "http://${PREFILL_IP}:${PREFILL_PORT}" "${BOOTSTRAP_PORT}" \
  --decode "http://${DECODE_IP}:${DECODE_PORT}" \
  --health-check-timeout-secs 30 \
  --health-failure-threshold 10 \
  --cb-failure-threshold 50 \
  --cb-timeout-duration-secs 10 \
  --retry-max-retries 10 \
  --retry-initial-backoff-ms 200 \
  --retry-max-backoff-ms 5000 \
  --disable-health-check \
  2>&1 | tee "${LOG_FILE}"
# --prefill http://10.2.14.69:30032 8998 \
