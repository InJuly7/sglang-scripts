#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
SGLANG_SOURCE="${SGLANG_SOURCE:-${SGLANG_SOURCE_ROOT:-${PROJECT_DIR}/code/sglang-das}}"
export PYTHONPATH="${SGLANG_SOURCE}/python${PYTHONPATH:+:${PYTHONPATH}}"
export NO_PROXY="*" no_proxy="*"
export SGLANG_BENCH_REQUEST_TIMEOUT="${SGLANG_BENCH_REQUEST_TIMEOUT:-3600}"

# 公共配置：各数据集使用相同的请求数、全局并发和输出设置。
DATASET_NAME="${DATASET_NAME:-generated-shared-prefix}"
SKIP_DECODE_TPOT50="${SKIP_DECODE_TPOT50:-0}"
for arg in "$@"; do
    case "${arg}" in
        --skip-decode-tpot50) SKIP_DECODE_TPOT50=1 ;;
        generated-shared-prefix|random-ids|random-ids-raw) DATASET_NAME="${arg}" ;;
        *) echo "不支持的参数：${arg}" >&2; exit 2 ;;
    esac
done
BASE_URL="${BASE_URL:-http://10.41.103.12:30033}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Channel-INT4-w4a16}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-${MODEL_PATH}}"
REQUEST_COUNTS="${REQUEST_COUNTS:-128}"   # 总请求数列表，与 CONCURRENCIES 按下标配对。
CONCURRENCIES="${CONCURRENCIES:-32}"      # 全局并发列表,
OUTPUT_LEN="${OUTPUT_LEN:-1}"
REQUEST_RATE="${REQUEST_RATE:-inf}"
SEED="${SEED:-897}"
WARMUP_REQUESTS="${WARMUP_REQUESTS:-1}"
FAKE_PREFILL="${FAKE_PREFILL:-0}"
OUT_DIR="${OUT_DIR:-$(python3 "${PROJECT_DIR}/tools/log_paths.py" --task perf)}"

if [[ "${FAKE_PREFILL}" != 0 && "${FAKE_PREFILL}" != 1 ]]; then
    echo "FAKE_PREFILL 必须为 0 或 1" >&2
    exit 2
fi
if [[ "${SKIP_DECODE_TPOT50}" != 0 && "${SKIP_DECODE_TPOT50}" != 1 ]]; then
    echo "SKIP_DECODE_TPOT50 必须为 0 或 1" >&2
    exit 2
fi
if [[ ! "${OUTPUT_LEN}" =~ ^[1-9][0-9]*$ ]]; then
    echo "OUTPUT_LEN 必须为正整数" >&2
    exit 2
fi
if [[ "${FAKE_PREFILL}" == 1 ]]; then
    TEST_STAGE=decode
elif [[ "${OUTPUT_LEN}" == 1 ]]; then
    TEST_STAGE=prefill
else
    TEST_STAGE=e2e
fi

read -r -a request_counts <<< "${REQUEST_COUNTS}"
read -r -a concurrencies <<< "${CONCURRENCIES}"

# 只解析当前数据集的输入列表；配对长度按下标对应，不做笛卡尔积。
case "${DATASET_NAME}" in
    generated-shared-prefix)
        read -r -a system_prompt_tokens <<< "${SYSTEM_PROMPT_TOKENS:-79872}"
        read -r -a question_tokens <<< "${QUESTION_TOKENS:-7168}"
        input_count=${#system_prompt_tokens[@]}
        input_values=("${system_prompt_tokens[@]}" "${question_tokens[@]}")
        ;;
    random-ids)
        read -r -a input_lengths <<< "${INPUT_LEN:-87040}"
        input_count=${#input_lengths[@]}
        input_values=("${input_lengths[@]}")
        ;;
    random-ids-raw)
        read -r -a input_lengths <<< "${INPUT_LEN:-17408}"
        read -r -a shared_prefix_lengths <<< "${SHARED_PREFIX_LEN:-5222}"
        input_count=${#input_lengths[@]}
        input_values=("${input_lengths[@]}" "${shared_prefix_lengths[@]}")
        ;;
    *) echo "不支持的数据集：${DATASET_NAME}" >&2; exit 2 ;;
esac

mkdir -p "${OUT_DIR}"
for (( input_index=0; input_index<input_count; input_index++ )); do
    for (( pair_index=0; pair_index<${#request_counts[@]}; pair_index++ )); do
        num_prompts="${request_counts[pair_index]}"
        global_concurrency="${concurrencies[pair_index]}"
        # 只切换数据集及其配套参数，其余参数共用。
        case "${DATASET_NAME}" in
            generated-shared-prefix)
                SYSTEM_PROMPT_TOKENS="${system_prompt_tokens[input_index]}"
                QUESTION_TOKENS="${question_tokens[input_index]}"
                MAX_NEW_TOKENS="${MAX_NEW_TOKENS:-${OUTPUT_LEN}}"
                TEMPERATURE="${TEMPERATURE:-0}"
                IGNORE_EOS="${IGNORE_EOS:-true}"
                NAME_PREFIX="${TEST_STAGE}_${SYSTEM_PROMPT_TOKENS}_${QUESTION_TOKENS}_${OUTPUT_LEN}"
                FAKE_BOOTSTRAP_FIELDS=""
                if [[ "${FAKE_PREFILL}" == 1 ]]; then
                    FAKE_BOOTSTRAP_FIELDS=', "bootstrap_host": "2.2.2.2", "bootstrap_room": 0'
                fi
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
                        }${FAKE_BOOTSTRAP_FIELDS}
                    }"
                ) ;;
            random-ids)
                INPUT_LEN="${input_lengths[input_index]}"
                RANDOM_RANGE_RATIO="${RANDOM_RANGE_RATIO:-1.0}"
                MAX_NEW_TOKENS="${MAX_NEW_TOKENS:-${OUTPUT_LEN}}"
                TEMPERATURE="${TEMPERATURE:-0}"
                IGNORE_EOS="${IGNORE_EOS:-true}"
                DP_SIZE="${DP_SIZE:-16}"  # 仅用于 random-ids 的日志标识，不换算全局并发。
                NAME_PREFIX="${TEST_STAGE}_${INPUT_LEN}_${OUTPUT_LEN}_dp${DP_SIZE}"
                SUMMARY="input=${INPUT_LEN}, output=${OUTPUT_LEN}, dp_size=${DP_SIZE}, fake_prefill=${FAKE_PREFILL}"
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
                )
                if [[ "${FAKE_PREFILL}" == 1 ]]; then
                    DATASET_ARGS+=(--fake-prefill)
                fi
                ;;
            random-ids-raw)
                INPUT_LEN="${input_lengths[input_index]}"
                RANDOM_RANGE_RATIO="${RANDOM_RANGE_RATIO:-1.0}"
                SHARED_PREFIX_LEN="${shared_prefix_lengths[input_index]}"
                TOKENIZER="${TOKENIZER:-${MODEL_PATH}}"
                DATASET="${DATASET:-${SCRIPT_DIR}/dataset/ShareGPT_V3_unfiltered_cleaned_split.json}"
                NAME_PREFIX="${TEST_STAGE}_raw_${INPUT_LEN}_${SHARED_PREFIX_LEN}_${OUTPUT_LEN}"
                SUMMARY="input=${INPUT_LEN}, shared_prefix=${SHARED_PREFIX_LEN}, output=${OUTPUT_LEN}, tokenizer=${TOKENIZER}, dataset=${DATASET}"
                DATASET_ARGS=(
                    --tokenizer "${TOKENIZER}"
                    --dataset-name random-ids-raw
                    --dataset-path "${DATASET}"
                    --random-input-len "${INPUT_LEN}"
                    --random-output-len "${OUTPUT_LEN}"
                    --random-range-ratio "${RANDOM_RANGE_RATIO}"
                    --random-ids-raw-shared-prefix-len "${SHARED_PREFIX_LEN}"
                )
                if [[ "${FAKE_PREFILL}" == 1 ]]; then
                    BOOTSTRAP_HOST="${BOOTSTRAP_HOST:-2.2.2.2}"
                    BOOTSTRAP_ROOM="${BOOTSTRAP_ROOM:-0}"
                    DATASET_ARGS+=(--extra-request-body "{
                        \"bootstrap_host\": \"${BOOTSTRAP_HOST}\",
                        \"bootstrap_room\": ${BOOTSTRAP_ROOM}
                    }")
                fi
                ;;
            *) echo "不支持的数据集：${DATASET_NAME}" >&2; exit 2 ;;
        esac

        log_file="$(python3 "${PROJECT_DIR}/tools/log_paths.py" --task perf \
            --directory "${OUT_DIR}" --name "${NAME_PREFIX}_requests${num_prompts}_global${global_concurrency}")"
        name="$(basename -- "${log_file}" .log)"
        {
            echo "=== ${DATASET_NAME} benchmark ==="
            echo "${SUMMARY}"
            echo "request_rate=${REQUEST_RATE}, fake_prefill=${FAKE_PREFILL}, test_stage=${TEST_STAGE}, skip_decode_tpot50=${SKIP_DECODE_TPOT50}"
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
                --output-details \
                --output-file "${OUT_DIR}/${name}.jsonl" \
                --disable-tqdm
        } 2>&1 | tee "${OUT_DIR}/${name}.log"

        if [[ "${DATASET_NAME}" == random-ids && "${SKIP_DECODE_TPOT50}" == 1 ]]; then
            # 从本轮 JSONL 汇总结果读取平均 TPOT（毫秒），避免解析终端输出。
            mean_tpot_ms=$(python3 - "${OUT_DIR}/${name}.jsonl" <<'PY_METRIC'
import json
import math
from pathlib import Path
import sys

try:
    lines = Path(sys.argv[1]).read_text().splitlines()
    result = json.loads(next(line for line in reversed(lines) if line.strip()))
    value = result["mean_tpot_ms"]
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError("mean_tpot_ms 必须为数值")
    if not math.isfinite(value) or value < 0:
        raise ValueError("mean_tpot_ms 必须为有限的非负数")
except (OSError, ValueError, KeyError, StopIteration) as error:
    print(f"无法读取本轮平均 TPOT：{sys.argv[1]}：{error}", file=sys.stderr)
    sys.exit(1)
print(value)
PY_METRIC
            )
            if awk -v tpot="${mean_tpot_ms}" 'BEGIN { exit !(tpot > 50) }'; then
                echo "平均 TPOT=${mean_tpot_ms} ms > 50 ms，结束 input=${INPUT_LEN} 的剩余请求数/并发配对。" \
                    | tee -a "${OUT_DIR}/${name}.log"
                break
            fi
        fi
    done
done
