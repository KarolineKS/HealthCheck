#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64 || { echo "Precisa de um Mac Apple Silicon."; exit 2; }
free_kb="$(df -Pk . | awk 'END {print $4}')"
(( free_kb >= 9*1024*1024 )) || { echo "Menos de 9 GiB livres. Não iniciar."; exit 2; }
free_ram="$(/usr/bin/memory_pressure | awk '/System-wide memory free percentage/ {gsub(/%/,"",$NF);print $NF}')"
[[ "$free_ram" =~ ^[0-9]+$ ]] && (( free_ram >= 25 )) || { echo "Memória pressionada; adiar o treino."; exit 2; }
export HF_HOME="$PWD/.mlx/hf" HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
PY="$PWD/.mlx/venv/bin/python"
MODEL=mlx-community/Qwen3-1.7B-4bit
"$PY" ml/make_dataset.py
mkdir -p .mlx/runs
RUN="$(mktemp -d "$PWD/.mlx/runs/pulso-XXXXXX")"
echo "Relatórios: $RUN"
"$PY" -c 'from mlx_lm import load; import mlx.core as mx; assert mx.metal.is_available(); load("mlx-community/Qwen3-1.7B-4bit")'
export HF_HUB_OFFLINE=1
"$PY" ml/evaluate.py --model "$MODEL" --output "$RUN/base.json"
nice -n 12 .mlx/venv/bin/mlx_lm.lora --model "$MODEL" --train \
  --data .mlx/data --adapter-path "$RUN/adapter" --mask-prompt \
  --batch-size 1 --num-layers 4 --max-seq-length 384 --iters 72 --seed 42 \
  --learning-rate 1e-4 --val-batches 6 --steps-per-eval 24 --steps-per-report 12 \
  --save-every 24 --grad-checkpoint 2>&1 | tee "$RUN/train.log"
"$PY" ml/evaluate.py --model "$MODEL" --adapter "$RUN/adapter" --output "$RUN/adapter.json"
echo "Comparar $RUN/base.json e $RUN/adapter.json. Avaliar respostas qualitativamente antes de usar no app."
