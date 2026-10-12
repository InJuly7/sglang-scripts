#!/usr/bin/env bash
set -euo pipefail

unset HTTP_PROXY
unset HTTPS_PROXY
unset ALL_PROXY
unset http_proxy
unset https_proxy
unset all_proxy


SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
SGLANG_SOURCE="${SGLANG_SOURCE:-${PROJECT_DIR}/../sglang-das}"
export PYTHONPATH="${SGLANG_SOURCE}/python${PYTHONPATH:+:${PYTHONPATH}}"

DP_SIZE="${DP_SIZE:-16}"
INPUT_LEN=$((85 * 1024))
OUTPUT_LEN=$((900))
BASE_URL="${BASE_URL:-http://10.41.103.19:30032}"
MODEL_PATH="${MODEL_PATH:-/model/GLM-5.3-Flash-CHANNEL-INT8-w8a8-v3-same-as-iter_0033200}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-${MODEL_PATH}}"

BASE_HOST="${BASE_URL#*://}"
BASE_HOST="${BASE_HOST%%/*}"
BASE_HOST="${BASE_HOST%%:*}"
export NO_PROXY="127.0.0.1,localhost,${BASE_HOST}"
export no_proxy="${NO_PROXY}"

run_id="$(date +%d%H%M%S)"
input_len_k=$((INPUT_LEN / 1024))
# output_len_k=$((OUTPUT_LEN / 1024))
output_len_k=$(awk "BEGIN {printf \"%.2f\", $OUTPUT_LEN / 1024}")
out_dir="${OUT_DIR:-${SCRIPT_DIR}/bench_${input_len_k}k_in_${output_len_k}k_out_fakepd_${run_id}}"
mkdir -p "${out_dir}"

warmup_output_len=32
echo "Running warmup: input=${INPUT_LEN}, output=${warmup_output_len}"

python3 -m sglang.bench_serving \
    --backend sglang \
    --base-url "${BASE_URL}" \
    --model "${MODEL_PATH}" \
    --served-model-name "${SERVED_MODEL_NAME}" \
    --dataset-name random-ids \
    --tokenize-prompt \
    --num-prompts 1 \
    --random-input-len "${INPUT_LEN}" \
    --random-output-len "${warmup_output_len}" \
    --random-range-ratio 1.0 \
    --request-rate inf \
    --max-concurrency 1 \
    --fake-prefill \
    --warmup-requests 0 \
    --extra-request-body "{\"sampling_params\":{\"temperature\":0, \"max_new_tokens\":${warmup_output_len},\"ignore_eos\":true}}" \
    --disable-tqdm \
    >"${out_dir}/warmup.log" 2>&1

echo "Warmup completed"

for per_dp_bs in {1..8}; do
    global_concurrency=$((DP_SIZE * per_dp_bs))
    request_num=$((global_concurrency * 4))

    echo "Running per-GPU concurrency=${per_dp_bs}, global concurrency=${global_concurrency}, requests=${request_num}"

    python3 -m sglang.bench_serving \
        --backend sglang \
        --base-url "${BASE_URL}" \
        --model "${MODEL_PATH}" \
        --served-model-name "${SERVED_MODEL_NAME}" \
        --dataset-name random-ids \
        --tokenize-prompt \
        --num-prompts "${request_num}" \
        --random-input-len "${INPUT_LEN}" \
        --random-output-len "${OUTPUT_LEN}" \
        --random-range-ratio 1.0 \
        --request-rate inf \
        --max-concurrency "${global_concurrency}" \
        --fake-prefill \
        --warmup-requests 0 \
        --extra-request-body "{\"sampling_params\":{\"temperature\":0,\"max_new_tokens\":${OUTPUT_LEN},\"ignore_eos\":true}}" \
        --output-details \
        --output-file "${out_dir}/perdp${per_dp_bs}_global${global_concurrency}.jsonl" \
        --disable-tqdm \
        >"${out_dir}/perdp${per_dp_bs}_${INPUT_LEN}_out${OUTPUT_LEN}_fake.log" 2>&1

    echo "Bench per-GPU concurrency=${per_dp_bs}, global concurrency=${global_concurrency}, requests=${request_num} test completed"
done


# per_dp_bs=8
# global_concurrency=$((DP_SIZE * per_dp_bs))
# request_num=2048

# echo "Running per-GPU concurrency=${per_dp_bs}, global concurrency=${global_concurrency}, requests=${request_num}"

# python3 -m sglang.bench_serving \
#     --backend sglang \
#     --base-url "${BASE_URL}" \
#     --model "${MODEL_PATH}" \
#     --served-model-name "${SERVED_MODEL_NAME}" \
#     --dataset-name random-ids \
#     --tokenize-prompt \
#     --num-prompts "${request_num}" \
#     --random-input-len "${INPUT_LEN}" \
#     --random-output-len "${OUTPUT_LEN}" \
#     --random-range-ratio 1.0 \
#     --request-rate inf \
#     --max-concurrency "${global_concurrency}" \
#     --fake-prefill \
#     --warmup-requests 0 \
#     --extra-request-body "{\"sampling_params\":{\"temperature\":0,\"max_new_tokens\":${OUTPUT_LEN},\"ignore_eos\":true}}" \
#     --output-details \
#     --output-file "${out_dir}/perdp${per_dp_bs}_global${global_concurrency}.jsonl" \
#     --disable-tqdm \
#     >"${out_dir}/perdp${per_dp_bs}_${INPUT_LEN}_out${OUTPUT_LEN}_fake.log" 2>&1

# echo "Bench per-GPU concurrency=${per_dp_bs}, global concurrency=${global_concurrency}, requests=${request_num} test completed"
