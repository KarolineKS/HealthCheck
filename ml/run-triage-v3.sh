#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -sm)" == "Darwin arm64" ]] || exit 2
avail="$(df -Pk . | awk 'END {print $4}')"
memory="$(/usr/bin/memory_pressure | awk '/System-wide memory free percentage/ {gsub(/%/, "", $NF); print $NF}')"
(( avail >= 9*1024*1024 )) && [[ "$memory" =~ ^[0-9]+$ ]] && (( memory >= 25 )) || { echo "Adiar: disco ou memória insuficiente."; exit 2; }
export HF_HOME="$PWD/.mlx/hf" HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1 PYTHONUNBUFFERED=1
py="$PWD/.mlx/venv/bin/python"
model=mlx-community/Qwen3-1.7B-4bit
previous="${1:-$PWD/.mlx/runs/pulso-triage-v2-bzXN5c/adapter}"
test -f "$previous/adapters.safetensors"
run="$(mktemp -d "$PWD/.mlx/runs/pulso-triage-v3-XXXXXX")"
echo "Relatórios: $run"
"$py" ml/triage_v3.py make --data "$run/datasets"
nice -n 12 "$py" -c 'import sys; import mlx.core as mx; from mlx_lm.lora import main; assert mx.metal.is_available(); mx.set_default_device(mx.gpu); print("Training on",mx.default_device(),mx.device_info()["device_name"],flush=True); sys.argv=["mlx_lm.lora"]+sys.argv[1:]; main()' \
 --model "$model" --train --resume-adapter-file "$previous/adapters.safetensors" --data "$run/datasets" --adapter-path "$run/adapter" \
 --mask-prompt --batch-size 1 --num-layers 4 --max-seq-length 900 --iters 144 --seed 62 \
 --learning-rate 6e-5 --val-batches 12 --steps-per-eval 48 --steps-per-report 24 --save-every 48 --grad-checkpoint 2>&1 | tee "$run/train.log"
for split in new regression; do
 nice -n 10 "$py" ml/triage_v3.py evaluate --data "$run/datasets/$split" --adapter "$previous" --output "$run/v2-$split.json"
 nice -n 10 "$py" ml/triage_v3.py evaluate --data "$run/datasets/$split" --adapter "$run/adapter" --output "$run/v3-$split.json"
done
