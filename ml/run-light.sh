#!/bin/bash
# Runs a command so that it does not slow the Mac down for other work.
#
#   ml/run-light.sh [--max-load N] [--threads N] [--] command args…
#
# - Waits until the 1-minute load average is below N (default: half the cores), then starts.
# - Runs at the lowest CPU and I/O priority (`taskpolicy -b`, `nice -n 19`).
# - Limits the threads of the numeric libraries (default 3 of the cores) and the share of the
#   GPU memory PyTorch may take, so a training run leaves room for Xcode and the simulator.
# - Stops the command and waits again while the load stays above twice the limit; it
#   continues afterwards (SIGSTOP / SIGCONT), so no work is lost.
#
# Environment: ML_MAX_LOAD, ML_THREADS override the defaults.
set -euo pipefail

cores=$(sysctl -n hw.ncpu)
max_load=${ML_MAX_LOAD:-$((cores / 2))}
threads=${ML_THREADS:-3}
while [[ ${1:-} == --* ]]; do
    case $1 in
        --max-load) max_load=$2; shift 2 ;;
        --threads) threads=$2; shift 2 ;;
        --) shift; break ;;
        *) echo "unknown option $1" >&2; exit 64 ;;
    esac
done
[[ $# -gt 0 ]] || { echo "usage: run-light.sh [--max-load N] [--threads N] [--] command…" >&2; exit 64; }

load() { sysctl -n vm.loadavg | awk '{print int($2)}'; }

while (( $(load) >= max_load )); do
    echo "[run-light] load $(load) ≥ $max_load, waiting …" >&2
    sleep 30
done

export OMP_NUM_THREADS=$threads VECLIB_MAXIMUM_THREADS=$threads MKL_NUM_THREADS=$threads
export NUMEXPR_NUM_THREADS=$threads OPENBLAS_NUM_THREADS=$threads
# PyTorch on Apple GPUs: at most 40 % of the unified memory.
export PYTORCH_MPS_HIGH_WATERMARK_RATIO=${PYTORCH_MPS_HIGH_WATERMARK_RATIO:-0.4}
export PYTORCH_ENABLE_MPS_FALLBACK=1

taskpolicy -b nice -n 19 "$@" &
child=$!
trap 'kill "$child" 2>/dev/null' INT TERM

stopped=0
while kill -0 "$child" 2>/dev/null; do
    now=$(load)
    if (( stopped == 0 && now >= max_load * 2 )); then
        kill -STOP "$child" 2>/dev/null && stopped=1
        echo "[run-light] load $now, paused" >&2
    elif (( stopped == 1 && now < max_load )); then
        kill -CONT "$child" 2>/dev/null && stopped=0
        echo "[run-light] load $now, continued" >&2
    fi
    sleep 10
done
wait "$child"
