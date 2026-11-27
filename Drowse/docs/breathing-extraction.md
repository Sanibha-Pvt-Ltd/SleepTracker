# Breathing extraction from the saved overnight audio (breath-extractor-v2)

Nights used: 24 Oct (02:21-08:05, 5h44) and 25 Oct (05:06-07:27, 2h21). Originals are preserved in
`diagnostics/2026-10-25-night/` and `diagnostics/2026-10-26-night/`.

## 1. The audio

Both nights have complete raw audio (35 and 15 segments of 10 min). Each decodes to exactly the timeline length
(20,637 s and 8,442 s), with no gap or restart. The files are **16 kHz mono AAC at 32 kbps**, resampled from the
microphone's 48 kHz. Consequences: nothing above 8 kHz; the codec may already have discarded faint hiss that sits under
loud noise, so what can be proven offline is a lower bound for what the live 48 kHz path could see. The stored
per-minute measurements alone could only be re-scored, not re-extracted (a new filter or noise estimate needs samples).

## 2. Clip inspection (8 clips of 60 s: spectrogram, whitened spectrogram, band envelopes)

Seven clips are fan-dominated, one (24 Oct 02:29, user awake) has irregular broadband bursts from movement or rustling.
In the seven fan clips the spectrum is smooth and steady with no tonal peaks, and after removing the steady background
there is only speckle: **no identifiable breath** in any clip, including the stretch where a steady 10.05 /min
modulation exists (24 Oct 04:21; the rate is too constant to be human, see `sleep-science.md`). Audio playback could not
be done in this environment. So there is no real-breath ground truth, and breaths below the noise cannot be excluded.

## 3. Implementation review (version 1)

| Item | Finding |
|---|---|
| Sample rate | No defect: the offline 16 kHz reproduction of the live 48 kHz result matched (127 vs 119 flagged minutes, 0 rhythm minutes) |
| Timing | No defect: 100 ms frames, 600 per minute |
| Clipping | Not a factor: clipped fraction 0 on both nights |
| Normalisation | By the minute's median in both detectors; fine |
| **Filtering** | **Design weakness:** one 2nd-order band-pass (Q 0.5, centre 700 Hz), only -12 dB at 84 Hz, so fan rumble leaked in |
| Signal | Insufficient: no identifiable breath exists in the inspected audio |

## 4-5. Offline comparison (real fan noise from the nights + injected breaths at known times)

48 noise-only minutes (no movement, speech or sound events) split into 24 development and 24 held-out minutes. Breath
bursts (1.0-1.6 s, spectrum 250 Hz-1 kHz falling above) injected every 4 s +/-30% at in-band SNR from -18 to +3 dB. All
front-ends feed the same unchanged `BreathEventDetector`. Tuning used the development set only.

Held-out minutes (24):

| Front-end | Noise-only minutes flagged as breathing | Stray peaks / min (noise) | Recall at -6 dB | at -3 dB | at -9 dB |
|---|---|---|---|---|---|
| F0 v1 band-pass | 3 | 2.5 | 60% | 88% | 13% |
| **F1 4th-order 250-1900 Hz (selected)** | **1** | 1.6 | **81%** | **94%** | 21% |
| F2 adaptive spectral subtraction | 1 | **10.6** | 93% | 94% | 81% (with 1.8 false peaks/min) |
| F3 per-band noise-normalised envelope | 9 | 4.8 | 93% | 95% | 92% |

Development minutes gave the same picture (F0 4/24 flagged, F1 0/24). F2 was tuned over 18 settings: it never fell below
2/24 flagged minutes and always produced many stray peaks (denoising artefacts). F3 flags 8-9 of 24 noise minutes and
fails on loud breaths. **F2 and F3 are rejected; F1 is selected.** Nothing acceptable recovers a breath below about
-9 dB in-band against this fan. Whether real breathing in these rooms is above that is unknown.

## 6. Integrated change

`BreathingEnvelope` is now F1 (double precision, constant memory: four filter sections and one partial frame).
`AudioReprocessor` recomputes a saved night's breathing features from its audio in 10 s chunks, placing minutes by the
timeline's wall-clock times, resetting on gaps, and refusing minutes with under 54 s of audio ("no audio", never filled).
"Reanalyse saved night" has a "Recompute breathing from saved audio" action that stores a separate versioned result.

## 7. Result on the real nights (recomputed from audio, then the unchanged stage engine)

| Night | Minutes flagged as breathing (stored v1 -> v2) | Stage totals |
|---|---|---|
| 24 Oct (344 min) | 119 -> 37 | Awake 25 min, Light 0, Deep 0, REM 0, Stage unavailable 319 (5h 19m), No data 0 |
| 25 Oct (141 min; 137 recomputed, 4 partial) | 13 -> 10 | Awake 0, Light 0, Deep 0, REM 0, Stage unavailable 141 (2h 21m), No data 0 |

Totals are identical before and after recomputation. The 37 and 10 remaining flagged minutes are not independent noise
(24 Oct: 5 runs of 3 or more consecutive minutes against about 0.4 expected by chance; longest run 8 min), but no run
reaches the 10 minutes the rules need, and the audio cannot say whether the structure is breathing or a slow machine
pattern. **Breathing remains unrecoverable from this audio. Better extraction does not validate any stage.**
