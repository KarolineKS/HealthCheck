#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -sm)" == "Darwin arm64" ]] || exit 2
avail="$(df -Pk . | awk 'END {print $4}')"
memory="$(/usr/bin/memory_pressure | awk '/System-wide memory free percentage/ {gsub(/%/, "", $NF); print $NF}')"
(( avail >= 9*1024*1024 )) && [[ "$memory" =~ ^[0-9]+$ ]] && (( memory >= 25 )) || { echo "Adiar: volume ou memória insuficiente."; exit 2; }
export HF_HOME="$PWD/.mlx/hf" HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1 PYTHONUNBUFFERED=1
py="$PWD/.mlx/venv/bin/python"
previous="${1:-$PWD/.mlx/runs/pulso-triage-v4-APJ9oi/adapter}"
test -f "$previous/adapters.safetensors"
run="$(mktemp -d "$PWD/.mlx/runs/pulso-ranking-v5-XXXXXX")"
echo "Relatórios: $run"
"$py" ml/rank_v5.py make --data "$run/datasets"
nice -n 12 "$py" -c 'import sys; import mlx.core as mx; from mlx_lm.lora import main; assert mx.metal.is_available(); mx.set_default_device(mx.gpu); print("Training on", mx.default_device(), mx.device_info()["device_name"]); sys.argv=["mlx_lm.lora"]+sys.argv[1:]; main()' \
 --model mlx-community/Qwen3-1.7B-4bit --train --resume-adapter-file "$previous/adapters.safetensors" \
 --data "$run/datasets" --adapter-path "$run/adapter" --mask-prompt --batch-size 2 --num-layers 4 \
 --max-seq-length 640 --iters 144 --seed 42 --learning-rate 7e-5 --val-batches 10 \
 --steps-per-eval 48 --steps-per-report 24 --save-every 48 --grad-checkpoint 2>&1 | tee "$run/train.log"
nice -n 10 "$py" ml/rank_v5.py evaluate --data "$run/datasets" --adapter "$previous" --output "$run/v4.json"
nice -n 10 "$py" ml/rank_v5.py evaluate --data "$run/datasets" --adapter "$run/adapter" --output "$run/v5.json"
