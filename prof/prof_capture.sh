#!/usr/bin/env bash
set -euo pipefail

# 仅在服务日志连续、稳定输出 Decode batch 后调用，空闲和预热期间不抓取。
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
LOG_FILE="$(python3 "${PROJECT_DIR}/tools/log_paths.py" --task prof --name prof_capture)"
exec > >(tee "${LOG_FILE}") 2>&1
echo "Log file: ${LOG_FILE}"
# output_dir 是服务端路径；远程服务可通过 PROF_OUTPUT_DIR 指定。
PROF_OUTPUT_DIR="${PROF_OUTPUT_DIR:-$(dirname -- "${LOG_FILE}")}"
PROFILE_ID="${PROFILE_ID:-glm53_flash_int8_ep16_fake_raw_in10240_out1024_prefix4096_bs128_req256_$(date +%Y%m%d_%H%M%S)}"

export NO_PROXY="*" no_proxy="*"

curl --fail-with-body --show-error --noproxy '*' -X POST http://10.41.103.19:30032/start_profile \
    -H "Content-Type: application/json" \
    -d "{
      \"output_dir\": \"${PROF_OUTPUT_DIR}\",
      \"profile_id\": \"${PROFILE_ID}\",
      \"start_step\": 1,
      \"num_steps\": 10,
      \"activities\": [\"CPU\", \"GPU\"]
    }"
