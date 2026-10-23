# PSG-Audio: access, license, format (investigated)

Source paper: Korompili et al., *PSG-Audio, a scored polysomnography dataset with simultaneous audio recordings for
sleep apnea studies*, Scientific Data 8:197 (2021), doi 10.1038/s41597-021-00977-w. Dataset: Science Data Bank
(ScienceDB), doi 10.11922/sciencedb.00345.

## Verified from the paper (read in full)

* 212 patients in the 2021 paper; the v3 release has 287 annotation files. All referred for sleep apnea at the
  Sismanoglio-Amalia Fleming hospital, Athens; 88.7% "severe apnea" (AHI >= 30), 76% male, mean age ~57.
  **This is a clinical sleep-apnea cohort, not the general population.**
* Only the first ~4 h (diagnostic part of a split-night PSG) is included, before CPAP titration.
* Audio: ambient condenser microphone (Behringer ECM8000, ~1 m above the head, flat 15 Hz-20 kHz) and a contact
  tracheal microphone, recorded at 48 kHz/24 bit by a separate Tascam recorder, then stored in the EDF as 16-bit
  channels `Microphone` (ambient) and `Tracheal` (contact). The 500 Hz `Snore` channel is a PSG sensor, not audio.
* Synchronisation: audio was aligned to the PSG by cross-correlating the high-quality tracheal signal with the PSG
  `Snore` channel (>= 10 min, Hilbert envelope); studies with > 2 s alignment error were rejected. Missing audio
  was zero-padded in the EDF. This is why constant-zero detection matters here.
* Scoring: sleep stages by a certified technician then a physician (not blind), AASM rules, 30 s epochs.
* Files: EDF cut into 1 h parts; `.rml` annotation files (Philips Sleepware G3).
* License: the paper states open access; the ScienceDB search snippet states CC BY 4.0.

## Verified on the real annotation files (287 `.rml`, downloaded)

* Structure: `PatientStudy` XML, one `Session` with `RecordingStart`, `Duration` (seconds, 1.33-9.02 h, median 4.52 h)
  and 1 h `Segment`s; stages are `<Stage Type=... Start=seconds/>` in `StagingData/UserStaging/NeuroAdultAASMStaging`.
  Types present: Wake, NonREM1, NonREM2, NonREM3, REM, NotScored, QuietSleep (zero-length marker at the end).
* All 287 files parse; **no stage boundary is off the 30 s grid**; 1 epoch in 166,147 is NotScored.
* One unique `PatientDBID` per file (no repeat patients among the files).
* Label distribution (annotation files only, 1,385.7 recorded hours): Awake 7.7%, **Light 82.8%**, **Deep 4.8%**,
  **REM 4.7%**. 162 of 287 nights contain **no N3 epoch at all** and 102 contain **no REM**. Per-night Deep share:
  median 0.0%, IQR 0.0-5.7%, max 48.7%.

Consequences: a majority-class ("always Light") baseline scores 82.8% accuracy, so accuracy is meaningless here;
macro-F1, Cohen's kappa and per-stage recall are the metrics that matter. Deep and REM have very few positive
examples and are concentrated in a minority of nights, so participant-level generalisation for those two stages is
the hard question and PSG-Audio alone may not support it. The pathological cohort (severe apnea, truncated nights,
fragmented sleep) also differs from the target users.

## Access status in this environment

| Item | Result |
|---|---|
| `doi.org/10.11922/sciencedb.00345` | redirects to `scidb.cn` |
| `scidb.cn` (also `download.scidb.cn`, `ftp.scidb.cn`) | **connection timeouts** from this network (tried several times, IPv4 and IPv6) |
| Mirror `Samuelsantos777/psg-audio-v3-unofficial-mirror` (HF) | file listing and the 287 `.rml` files **downloaded**; the 711 MB EDF parts are served from Hugging Face's storage hosts (`cas-server.xethub.hf.co`, CDN) which also **time out** here; 0 bytes received |
| Mirror `dust-systems/psg-audio` | a self-declared 59% partial mirror; same storage backend |
| Zenodo | no official copy found |

The Hugging Face repos are **unofficial** (their READMEs say so; the mirror's promised `SHA256SUMS.txt` does not exist
at the pinned revision), and the two mirrors describe different RML schemas than the real files. Treat any data
from them as unverified provenance until checked against the official release.

**Exact missing input:** the EDF audio parts (`APNEA_EDF/<id>/<id>[00n].edf`, ~0.71 GB per recorded hour, ~985 GB for
all 287 nights) from ScienceDB (official, FTP credentials are time-limited per the mirror README) or from a mirror
reachable from the machine running the pipeline. Place them next to the annotations as
`<raw-root>/APNEA_EDF/<session>/*.edf` and `<raw-root>/APNEA_RML/<session>.rml`; every command takes `--raw-root`.
(Disk: 168 GB free here, so the full dataset cannot be held locally; process in batches with `--sessions`.)

## What this repo does with the data

Manifest per session: participant id (`P<PatientDBID>`), session id, audio start time (`Session/RecordingStart`),
annotation origin (same instant), per-part offset/duration/sample rate/EDF-vs-segment start skew, label status counts,
source (official / unofficial mirror + revision). Validation flags: missing files, sample rate < 16 kHz, EDF start
differing from its segment by more than 1 s, parts off the 30 s grid, overlapping parts, audio ending before the
annotated recording, duplicate sessions, participants without a split.
