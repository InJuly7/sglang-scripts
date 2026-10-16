#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
SGLANG_SOURCE="${SGLANG_SOURCE:-${SGLANG_SOURCE_ROOT:-${PROJECT_DIR}/code/sglang-das}}"
export PYTHONPATH="${SGLANG_SOURCE}/python${PYTHONPATH:+:${PYTHONPATH}}"
export NO_PROXY="*" no_proxy="*"
export SGLANG_BENCH_REQUEST_TIMEOUT="${SGLANG_BENCH_REQUEST_TIMEOUT:-3600}"

# 公共配置：各数据集使用相同的请求数、全局并发和输出设置。
DATASET_NAME="${1:-${DATASET_NAME:-generated-shared-prefix}}"
BASE_URL="${BASE_URL:-http://10.41.103.19:30033}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-${MODEL_PATH}}"
REQUEST_COUNTS="${REQUEST_COUNTS:-128}"   # 总请求数列表，
CONCURRENCIES="${CONCURRENCIES:-32}"      # 全局并发列表,
OUTPUT_LEN="${OUTPUT_LEN:-1}"
REQUEST_RATE="${REQUEST_RATE:-inf}"
SEED="${SEED:-897}"
WARMUP_REQUESTS="${WARMUP_REQUESTS:-1}"
FAKE_PREFILL="${FAKE_PREFILL:-0}"          # 1：添加 --fake-prefill；0：不添加。
OUT_DIR="${OUT_DIR:-${SCRIPT_DIR}/bench_${DATASET_NAME}_$(date '+%d%H%M%S')}"

read -r -a request_counts <<< "${REQUEST_COUNTS}"
read -r -a concurrencies <<< "${CONCURRENCIES}"
FAKE_PREFILL_ARGS=()
if [[ "${FAKE_PREFILL}" == 1 ]]; then
    FAKE_PREFILL_ARGS=(--fake-prefill)
fi

for num_prompts in "${request_counts[@]}"; do
    # 只切换数据集及其配套参数，其余参数共用。
    case "${DATASET_NAME}" in
        generated-shared-prefix)
            SYSTEM_PROMPT_TOKENS="${SYSTEM_PROMPT_TOKENS:-79872}"
            QUESTION_TOKENS="${QUESTION_TOKENS:-7168}"
            MAX_NEW_TOKENS="${MAX_NEW_TOKENS:-${OUTPUT_LEN}}"
            TEMPERATURE="${TEMPERATURE:-0}"
            IGNORE_EOS="${IGNORE_EOS:-true}"
            NAME_PREFIX="prefill_${SYSTEM_PROMPT_TOKENS}_${QUESTION_TOKENS}_${OUTPUT_LEN}"
            SUMMARY="input=$((SYSTEM_PROMPT_TOKENS + QUESTION_TOKENS)), shared_prefix=${SYSTEM_PROMPT_TOKENS}, question=${QUESTION_TOKENS}, output=${OUTPUT_LEN}"
            DATASET_ARGS=(
                --dataset-name generated-shared-prefix
                --gsp-num-groups 1
                --gsp-prompts-per-group "${num_prompts}"
                --gsp-system-prompt-len "${SYSTEM_PROMPT_TOKENS}"
                --gsp-question-len "${QUESTION_TOKENS}"
                --gsp-output-len "${OUTPUT_LEN}"
                --extra-request-body "{
                    \"sampling_params\": {
                        \"temperature\": ${TEMPERATURE},
                        \"max_new_tokens\": ${MAX_NEW_TOKENS},
                        \"ignore_eos\": ${IGNORE_EOS}
                    }
                }"
            ) ;;
        random-ids)
            INPUT_LEN="${INPUT_LEN:-87040}"
            RANDOM_RANGE_RATIO="${RANDOM_RANGE_RATIO:-1.0}"
            MAX_NEW_TOKENS="${MAX_NEW_TOKENS:-${OUTPUT_LEN}}"
            TEMPERATURE="${TEMPERATURE:-0}"
            IGNORE_EOS="${IGNORE_EOS:-true}"
            DP_SIZE="${DP_SIZE:-16}"  # 仅用于 random-ids 的日志标识，不换算全局并发。
            NAME_PREFIX="decode_${INPUT_LEN}_${OUTPUT_LEN}_dp${DP_SIZE}"
            SUMMARY="input=${INPUT_LEN}, output=${OUTPUT_LEN}, dp_size=${DP_SIZE}"
            DATASET_ARGS=(
                --dataset-name random-ids
                --tokenize-prompt
                --random-input-len "${INPUT_LEN}"
                --random-output-len "${OUTPUT_LEN}"
                --random-range-ratio "${RANDOM_RANGE_RATIO}"
                --extra-request-body "{
                    \"sampling_params\": {
                        \"temperature\": ${TEMPERATURE},
                        \"max_new_tokens\": ${MAX_NEW_TOKENS},
                        \"ignore_eos\": ${IGNORE_EOS}
                    }
                }"
            ) ;;
        random-ids-raw)
            INPUT_LEN="${INPUT_LEN:-17408}"
            RANDOM_RANGE_RATIO="${RANDOM_RANGE_RATIO:-1.0}"
            SHARED_PREFIX_LEN="${SHARED_PREFIX_LEN:-5222}"
            TOKENIZER="${TOKENIZER:-${MODEL_PATH}}"
            DATASET="${DATASET:-${SCRIPT_DIR}/dataset/ShareGPT_V3_unfiltered_cleaned_split.json}"
            BOOTSTRAP_HOST="${BOOTSTRAP_HOST:-2.2.2.2}"
            BOOTSTRAP_ROOM="${BOOTSTRAP_ROOM:-0}"
            NAME_PREFIX="decode_raw_${INPUT_LEN}_${SHARED_PREFIX_LEN}_${OUTPUT_LEN}"
            SUMMARY="input=${INPUT_LEN}, shared_prefix=${SHARED_PREFIX_LEN}, output=${OUTPUT_LEN}, tokenizer=${TOKENIZER}, dataset=${DATASET}"
            DATASET_ARGS=(
                --tokenizer "${TOKENIZER}"
                --dataset-name random-ids-raw
                --dataset-path "${DATASET}"
                --random-input-len "${INPUT_LEN}"
                --random-output-len "${OUTPUT_LEN}"
                --random-range-ratio "${RANDOM_RANGE_RATIO}"
                --random-ids-raw-shared-prefix-len "${SHARED_PREFIX_LEN}"
                --extra-request-body "{
                    \"bootstrap_host\": \"${BOOTSTRAP_HOST}\",
                    \"bootstrap_room\": ${BOOTSTRAP_ROOM}
                }"
            ) ;;
        *) echo "不支持的数据集：${DATASET_NAME}" >&2; exit 2 ;;
    esac

    mkdir -p "${OUT_DIR}"
    for global_concurrency in "${concurrencies[@]}"; do
        name="${NAME_PREFIX}_requests${num_prompts}_global${global_concurrency}_$(date '+%d%H%M%S')"
        {
            echo "=== ${DATASET_NAME} benchmark ==="
            echo "${SUMMARY}"
            echo "request_rate=${REQUEST_RATE}, fake_prefill=${FAKE_PREFILL}"
            echo "--- ${name}: requests=${num_prompts}, concurrency=${global_concurrency} ---"
            echo "Output directory: ${OUT_DIR}"
            echo "Log file: ${OUT_DIR}/${name}.log"

            python3 -m sglang.bench_serving \
                --backend sglang \
                --base-url "${BASE_URL}" \
                --model "${MODEL_PATH}" \
                --served-model-name "${SERVED_MODEL_NAME}" \
                "${DATASET_ARGS[@]}" \
                --num-prompts "${num_prompts}" \
                --request-rate "${REQUEST_RATE}" \
                --max-concurrency "${global_concurrency}" \
                --seed "${SEED}" \
                --warmup-requests "${WARMUP_REQUESTS}" \
                "${FAKE_PREFILL_ARGS[@]}" \
                --output-details \
                --output-file "${OUT_DIR}/${name}.jsonl" \
                --disable-tqdm
        } 2>&1 | tee "${OUT_DIR}/${name}.log"
    done
done
