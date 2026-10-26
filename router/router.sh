#!/bin/bash
set -euo pipefail
unset HTTP_PROXY
unset HTTPS_PROXY
unset ALL_PROXY
unset http_proxy
unset https_proxy
unset all_proxy

LOCAL_IP="${LOCAL_IP:-10.41.103.12}"
PREFILL_IP="${PREFILL_IP:-10.41.103.12}"
DECODE_IP="${DECODE_IP:-10.41.103.10}"
ROUTER_PORT="${ROUTER_PORT:-30033}"
PREFILL_PORT="${PREFILL_PORT:-30000}"
DECODE_PORT="${DECODE_PORT:-30023}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8299}"
export NO_PROXY="127.0.0.1,localhost,${LOCAL_IP},${PREFILL_IP},${DECODE_IP}"
export no_proxy="${NO_PROXY}"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${SCRIPT_DIR}/logs"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/route_$(date +%d%H%M%S).log"

sglang-router launch \
  --host "${LOCAL_IP}" \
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
