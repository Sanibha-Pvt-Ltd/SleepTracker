#!/bin/bash
# Pilot: wait for the EDF download, then run the whole workflow on the 10 seeded-random sessions.
set -e
cd "$(dirname "$0")/.."; source .venv/bin/activate
true
C="--config configs/pilot.yaml"
sleepaudio $C manifest --raw-root data/raw/mirror
sleepaudio $C validate --raw-root data/raw/mirror || true
sleepaudio $C estimate --benchmark
sleepaudio $C preprocess --raw-root data/raw/mirror
sleepaudio $C extract
sleepaudio $C train --kind all --sweep --runs runs/pilot
sleepaudio $C select --runs runs/pilot
sleepaudio $C evaluate --runs runs/pilot --split val
sleepaudio $C evaluate --runs runs/pilot --split test
echo PILOT_FINISHED
