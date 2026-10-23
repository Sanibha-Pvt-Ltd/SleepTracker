#!/bin/bash
# Experiment 2: pilot sessions + 14 Deep/REM-enriched sessions, Deep/REM-stratified participant splits, fresh test set.
# Pilot features are reused (same config fingerprint); only new sessions are preprocessed/extracted.
set -e
cd "$(dirname "$0")/.."; source .venv/bin/activate
until grep -q DONE data/raw/download2.log; do sleep 30; done
C="--config configs/pilot.yaml"
sleepaudio $C manifest --raw-root data/raw/mirror --stratify
sleepaudio $C validate --raw-root data/raw/mirror || true
sleepaudio $C preprocess --raw-root data/raw/mirror
sleepaudio $C extract
sleepaudio $C train --kind all --sweep --runs runs/exp2
sleepaudio $C select --runs runs/exp2
sleepaudio $C evaluate --runs runs/exp2 --split val
sleepaudio $C evaluate --runs runs/exp2 --split test
echo EXP2_FINISHED
