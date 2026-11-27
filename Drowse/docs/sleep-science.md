# Sleep science behind the stage rules (`stage-rules-v2`)

Purpose: the phone-only stage rules may only produce a stage that sleep physiology allows. This file lists what the
literature says, how each fact became a rule, and what the rules still cannot know. Every threshold is a provisional
choice, not fitted to sleep data. Nothing here has been compared with polysomnography.

## What the sources say

| Fact | Value | Source |
|---|---|---|
| Stage shares in adults (share of sleep time) | N1 ~5%, N2 ~50%, N3 ~20%, REM ~25% (textbook). In 38 adults with no sleep apnea: N3 15.2% ± 14.6, N2 63.7 ± 14.6, REM 17.4 ± 7.6, N1 3.6 ± 4.2 | [PMC4246141](https://pmc.ncbi.nlm.nih.gov/articles/PMC4246141/); [Gutierrez 2016, PMC5027356](https://pmc.ncbi.nlm.nih.gov/articles/PMC5027356) |
| N3 timing | prominent in the first sleep cycle, concentrated in the first third of the night, diminishes later | [Medscape](https://emedicine.medscape.com/article/1188226-overview); [ScienceDirect Sleep Stage](https://www.sciencedirect.com/topics/immunology-and-microbiology/sleep-stage) |
| Episode lengths | N3 about 20–40 min; REM about 10–60 min; N2 10–25 min | [Sleep Foundation](https://www.sleepfoundation.org/stages-of-sleep) |
| Cycle and REM latency | first NREM–REM cycle 70–100 min, later cycles ~90–120; REM occurs 4–5 times in 8 h, first REM normally 70–120 min after sleep onset | [StatPearls NBK482512](https://www.ncbi.nlm.nih.gov/sites/books/NBK482512/); [NBK19956](https://www.ncbi.nlm.nih.gov/books/NBK19956/) |
| Breathing rate by stage | adults sleeping: 15.2–15.9 breaths/min in every sleep stage vs 16.8 awake (SD about 2.4 between people). **Rate does not separate stages** | Gutierrez 2016 |
| Breathing variability by stage | highest awake, high in REM, lowest in N3, falling from N1 to N3 | Gutierrez 2016; Kantelhardt 2003 and Rostig 2005 (cited there); [Nguyen 2016-style IBI studies](https://pubmed.ncbi.nlm.nih.gov/19864705) |
| Phone-sound staging accuracy in homes | best published trained model: 4-stage accuracy 59.4% (kappa 0.416); 3-stage 76.2% (Tran et al., JMIR 2023, n = 45 nights, deep learning). Home noise degrades it | [JMIR 2023](https://www.jmir.org/2023/1/e46216) |

## How the facts became rules

Rules can only remove a stage; they never add one and never rescale totals. Every removal states its reason.

| Rule | Limit | Reason (source above) |
|---|---|---|
| S8.implausible-deep-run | Deep run > 60 min rejected whole | an N3 episode is 20–40 min; a "very regular" hour-long run is more likely a steady sound |
| S8.deep-too-late | Deep more than 4 h after sleep onset rejected | N3 is concentrated early (first third ≈ 2.7 h of 8 h; 4 h leaves margin) |
| S8.implausible-deep-share | all Deep removed if > 40% of sleep minutes | N3 mean 15% ± 15 (SD); 40% is beyond mean + 1.6 SD |
| S8.rem-too-early | REM < 60 min after onset rejected | REM latency normally 70–120 min |
| S8.implausible-rem-run | REM run > 60 min rejected | REM episode 10–60 min |
| S8.implausible-rem-share | all REM removed if > 40% of sleep minutes | REM 17% ± 8 (SD), 20–25% textbook |
| S8.implausible-light-run | Light run > 120 min rejected | NREM cycles 70–120 min contain deeper sleep and REM |
| (existing) rate gate 8–27/min | outside → no stage | sleeping rate is about 15.5/min, SD 2.4 between people; rate is never used to pick a stage |
| (existing) Deep/Light/REM by interval variation | ≤ 8% / 8–18% / ≥ 20% (REM also needs good detection) | variability is the one breathing feature that follows depth: lowest in N3, higher in REM |

"Sleep onset" is the first minute of the first stretch with ≥ 10 minutes of breath evidence. The gates use minutes after
that point, not clock time.

Not done on purpose: no 90-minute cycle template, no target percentages, no smoothing toward a normal-looking night.
A real night that is unusual (very high N3 after sleep deprivation, early REM) would be refused here; that is the price
of not guessing.

## What the rules still cannot know

* They only see breathing sound, phone motion and sound events. They cannot see brain activity; N1/N2/N3/REM are defined
  by EEG, so every stage here is a hypothesis about breathing.
* A breathing-paced machine (fan, CPAP, humidifier) that runs for a normal episode length inside an otherwise plausible
  night still reads as Deep (test `testKnownFailure_ABreathingPacedMachine…`). Long runs and whole-night runs are now
  refused.
* A partner's or pet's breathing, lying awake still with calm breathing, and quiet breathing below the room noise.
* **No phone-microphone method works in every room.** Where the breathing is not audible above fan or air-conditioner
  noise, the correct output is "Stage unavailable" with the reason; the report says how many minutes were not heard.

## Offline check on the 24 Oct recording

A steady 10.05 /min modulation (SD 0.13 /min over 206 min, 2.4–7.9 kHz) was found; breathing rate wanders by more than
that, so it is more likely a machine. The detector was not changed to use it; with v2, a rhythm like that would also be
refused by the run and share gates. See `docs/phone-observations.md`.

## Breathing from the phone's motion (fan-independent channel)

Why: fan and air-conditioner noise is sound; it does not move the mattress. With the phone flat on the mattress near the
sleeper, breathing shifts the bed by a fraction of a milli-g at 0.1-0.6 Hz. Mattress/accelerometer respiration
algorithms reach about 1.3 breaths/min mean error and ~93% detection in clinical data
([PMC12864821](https://pmc.ncbi.nlm.nih.gov/articles/PMC12864821)); wearable accelerometers about 1.7-1.9 breaths/min
([PubMed 33019035](https://pubmed.ncbi.nlm.nih.gov/33019035)). A phone lying on a mattress is less established.

Detector (`MotionBreathingDetector`): continuous 0.1-0.6 Hz band-pass per axis, principal axis per minute, spectral peak
(rate, prominence, sharpness) plus individual breaths (interval mean/variation, coverage); a minute is detected only when
all agree. Its output feeds the same stage rules as audio breathing (motion wins where it detects; audio is the
fallback) and passes through the same plausibility gates.

Calibration on the real iPhone 15 at rest (`diagnostics/2026-10-25-motion-noise/`, 15 quiet minutes): band-passed noise
RMS 0.0002-0.0008 g (median 0.0003 g); noise prominence up to 9.9 and sharpness up to 0.39. Thresholds were set above
that: RMS >= 0.0004 g, prominence >= 18, sharpness >= 0.50. Result with those thresholds: 0 of 15 real noise minutes
detected. With a known breathing signal added to the real noise: 14-15 of 15 minutes detected from 0.8 mg peak
amplitude (jitter 5% and 30%), 9-11 of 15 at 0.5 mg, 0 of 15 at 0.3 mg; rate error about 0.1 /min.

**Not yet known:** how large breathing is on a real mattress under a sleeper with this phone. If it is below about
0.5 mg the channel will not detect it, and the stage stays unavailable with "Phone motion: tooWeak". The detector has
not been run on a person breathing. When the phone is not on the bed (table, floor) it finds nothing and the audio
channel is used as before.
