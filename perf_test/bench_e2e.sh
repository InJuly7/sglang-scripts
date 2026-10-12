#!/usr/bin/env bash
set -euo pipefail
unset HTTP_PROXY
unset HTTPS_PROXY
unset ALL_PROXY
unset http_proxy
unset https_proxy
unset all_proxy

# PD benchmark through the router, using generated shared prefixes.
BATCHES=(32)

BASE_URL="${BASE_URL:-http://10.41.103.19:30033}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-${MODEL_PATH}}"
BASE_HOST="${BASE_URL#*://}"  # 去掉协议：http://10.41.103.19:30033 --> 10.41.103.19:30033
BASE_HOST="${BASE_HOST%%/*}"  # 去掉路径：10.41.103.19:30033/v1 --> 10.41.103.19:30033（无路径则不变）
BASE_HOST="${BASE_HOST%%:*}"  # 去掉端口：10.41.103.19:30033 --> 10.41.103.19
export NO_PROXY="127.0.0.1,localhost,${BASE_HOST}"
export no_proxy="${NO_PROXY}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
SGLANG_SOURCE="${SGLANG_SOURCE:-${PROJECT_DIR}/../sglang-das}"
export PYTHONPATH="${SGLANG_SOURCE}/python${PYTHONPATH:+:${PYTHONPATH}}"
export SGLANG_BENCH_REQUEST_TIMEOUT=3600
SYSTEM_PROMPT_TOKENS=79872  # 共享前缀：由预热请求填充缓存。
QUESTION_TOKENS=7168  # 新增输入：79872 + 7168 = 87040 tokens（85K）。
OUTPUT_TOKENS=1
PROMPT_TOKENS=$((SYSTEM_PROMPT_TOKENS + QUESTION_TOKENS))
REQUEST_RATE="${REQUEST_RATE:-inf}"
PREFILL_GPU_COUNT=8

RUN_TIME="$(date '+%H%M%S')"
OUT_DIR="${OUT_DIR:-${SCRIPT_DIR}/bench_e2e_${PROMPT_TOKENS}_${OUTPUT_TOKENS}_${RUN_TIME}}"
mkdir -p "${OUT_DIR}"

echo "=== PD shared-prefix benchmark ==="
echo "input=${PROMPT_TOKENS}, shared_prefix=${SYSTEM_PROMPT_TOKENS}, question=${QUESTION_TOKENS}, output=${OUTPUT_TOKENS}"
echo "request_rate=${REQUEST_RATE}, prefill_gpus=${PREFILL_GPU_COUNT}"
echo "Output directory: ${OUT_DIR}"

for global_batch in "${BATCHES[@]}"; do
    # num_prompts=$((global_batch * 4))  # 请求数为并发数的 4 倍。
    num_prompts=128  # 请求数为128
    batch_time="$(date '+%H%M%S')"
    output_file="${OUT_DIR}/global${global_batch}_${batch_time}.jsonl"
    log_file="${OUT_DIR}/global${global_batch}_${batch_time}.log"

    echo "--- global${global_batch}_${batch_time}: requests=${num_prompts}, concurrency=${global_batch} ---"

    python3 -m sglang.bench_serving \
        --backend sglang \
        --base-url "${BASE_URL}" \
        --model "${MODEL_PATH}" \
        --served-model-name "${SERVED_MODEL_NAME}" \
        --dataset-name generated-shared-prefix \
        --num-prompts "${num_prompts}" \
        --gsp-num-groups 1 \
        --gsp-prompts-per-group "${num_prompts}" \
        --gsp-system-prompt-len "${SYSTEM_PROMPT_TOKENS}" \
        --gsp-question-len "${QUESTION_TOKENS}" \
        --gsp-output-len "${OUTPUT_TOKENS}" \
        --request-rate "${REQUEST_RATE}" \
        --max-concurrency "${global_batch}" \
        --seed 897 \
        --warmup-requests 1 \
        --output-details \
        --output-file "${output_file}" \
        2>&1 | tee "${log_file}"
done

#python3 "${SCRIPT_DIR}/summarize_bench_prefill_results_global.py" "${OUT_DIR}"
