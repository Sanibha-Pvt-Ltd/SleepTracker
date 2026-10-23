# Next steps after useful performance is demonstrated

Do not start these before the validation/test results justify it. Drowse's production staging is untouched; the
integration point is the existing `SleepStagingProvider` interface (see `Drowse/docs/sleep-staging.md`).

1. **Decide what ships.** Use per-stage results: show only stages whose per-stage recall/precision and per-night
   minute error pass thresholds fixed in advance with a sleep clinician; keep the rest "unavailable".
2. **Domain check on phone audio.** PSG-Audio is a 1 m condenser microphone in a hospital room. Re-evaluate on
   iPhone-recorded nights with synchronized PSG (docs/sleep-staging.md evaluation plan). Consider fine-tuning only after
   this check, and only with participant-disjoint splits.
3. **Compression** (frozen encoder is the cost: ~95 M parameters, 0.74 s per 30 s epoch on CPU):
   * measure distillation of the pooled, task-relevant representation into a small CNN/conformer on log-mel input;
   * evaluate int8/fp16 post-training quantisation against the fp32 reference on the same participants (per-stage metrics must
     not regress);
   * prune/truncate to the validation-selected layer (layers above it can be dropped, the config already records which).
4. **Core ML conversion.** `coremltools` from a TorchScript/`torch.export` of the encoder stack (fixed 30 s input,
   16 kHz, per-epoch normalisation implemented in Swift identically to `normalize_waveform`); verify numerically against PyTorch
   on stored epochs (max abs error budget set before converting); put the classifier head (and GRU) in a second Core ML model.
   Known risk: HuBERT's weight-normalised positional conv and group-norm CNN front end must be traced with fixed shapes.
5. **Resampling on device**: use `AVAudioConverter` (or vDSP polyphase) and check against the Python polyphase output on
   the same recordings. Quality gating (`digital_silence`, `zero_padded`, `constant_signal`, `clipped`, `corrupt`) must be
   ported with the same thresholds and unit-tested with the same cases.
6. **Real-iPhone performance testing**: per-epoch latency, memory, energy and thermal behaviour over 8 h on battery and
   charger, screen locked, with call/alarm/route-change interruptions; compare on-device output with the Python reference
   for the same audio (agreement, not accuracy). Include the context-model delay (`context_future x 30 s + 30 s`).
7. **Provider integration**: implement a `SleepStagingProvider` that returns `SleepStagePrediction`s from the Core ML model
   (timestamps from epoch index, probabilities exactly as the model outputs them, `modelVersion` = checkpoint hash,
   `inputQuality` from the quality flags). Probabilities are not calibrated confidence; calibrate on held-out nights
   before showing any confidence.
