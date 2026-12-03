#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -sm)" == "Darwin arm64" ]] || exit 2
available="$(df -Pk . | awk 'END {print $4}')"
memory="$(/usr/bin/memory_pressure | awk '/System-wide memory free percentage/ {gsub(/%/, "", $NF); print $NF}')"
(( available >= 9*1024*1024 )) && [[ "$memory" =~ ^[0-9]+$ ]] && (( memory >= 25 )) || { echo "Não iniciar: capacidade insuficiente."; exit 2; }
export HF_HOME="$PWD/.mlx/hf" HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
py="$PWD/.mlx/venv/bin/python"
model=mlx-community/Qwen3-1.7B-4bit
mkdir -p .mlx/runs
run="$(mktemp -d "$PWD/.mlx/runs/pulso-triage-v2-XXXXXX")"
echo "Relatórios: $run"
"$py" -c 'import mlx.core as mx; assert mx.metal.is_available(); mx.set_default_device(mx.gpu); print("GPU Metal:",mx.default_device(),mx.metal.device_info(),flush=True)'
"$py" ml/triage_v2.py make --data "$run/datasets"
# Resume the previously trained adapter in an independent run directory; never overwrite v1.
previous="$PWD/.mlx/runs/pulso-uoLiEM/adapter/adapters.safetensors"
test -f "$previous"
# Explicitly select Metal GPU in the process that performs training, not only in the preflight.
nice -n 12 "$py" -c 'import sys; import mlx.core as mx; from mlx_lm.lora import main; assert mx.metal.is_available(); mx.set_default_device(mx.gpu); sys.argv=["mlx_lm.lora"]+sys.argv[1:]; main()' \
 --model "$model" --train --resume-adapter-file "$previous" --data "$run/datasets" --adapter-path "$run/adapter" \
 --mask-prompt --batch-size 1 --num-layers 4 --max-seq-length 900 --iters 156 --seed 61 \
 --learning-rate 7e-5 --val-batches 9 --steps-per-eval 52 --steps-per-report 26 --save-every 52 --grad-checkpoint \
 2>&1 | tee "$run/train.log"
PYTHONUNBUFFERED=1 nice -n 10 "$py" ml/triage_v2.py evaluate --data "$run/datasets" --model "$model" --output "$run/base.json"
PYTHONUNBUFFERED=1 nice -n 10 "$py" ml/triage_v2.py evaluate --data "$run/datasets" --model "$model" --adapter "$(dirname "$previous")" --output "$run/v1.json"
PYTHONUNBUFFERED=1 nice -n 10 "$py" ml/triage_v2.py evaluate --data "$run/datasets" --model "$model" --adapter "$run/adapter" --output "$run/v2.json"
