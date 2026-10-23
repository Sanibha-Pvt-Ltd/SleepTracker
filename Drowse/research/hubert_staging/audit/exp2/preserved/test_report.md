# Evaluation on the `test` split

Epoch-level agreement with PSG expert scoring, over epochs with usable audio and a scored label.

## Coverage
```json
{
 "epochs": 3174,
 "scored_epochs": 3174,
 "valid_audio_epochs": 3149,
 "evaluated_epochs": 3149,
 "valid_audio_coverage_of_scored": 0.9921235034656585,
 "scored_epochs_without_usable_audio_by_reason": {
  "zero_padded": 1,
  "digital_silence": 24
 }
}
```

## Comparison

| model | macro F1 | kappa | accuracy | epochs |
|---|---|---|---|---|
| majority | 0.208 | 0.000 | 0.711 | 3149 |
| context | 0.417 | 0.177 | 0.574 | 3149 |
| pool | 0.366 | 0.136 | 0.551 | 3149 |

## majority

Confusion matrix (rows = reference, columns = predicted): awake, light, deep, rem
```
      0     247       0       0
      0    2238       0       0
      0     377       0       0
      0     287       0       0
```

| stage | precision | recall | F1 | support |
|---|---|---|---|---|
| awake | 0.000 | 0.000 | 0.000 | 247 |
| light | 0.711 | 1.000 | 0.831 | 2238 |
| deep | 0.000 | 0.000 | 0.000 | 377 |
| rem | 0.000 | 0.000 | 0.000 | 287 |

Predicted share: {'awake': 0.0, 'light': 1.0, 'deep': 0.0, 'rem': 0.0}  
Reference share: {'awake': 0.07843759923785329, 'light': 0.7107018100984439, 'deep': 0.1197205462051445, 'rem': 0.09114004445855828}  
Never predicted: ['awake', 'deep', 'rem']; Deep over-predicted: False

Per-night error (predicted - reference, minutes):

| night | epochs | TST | Deep | REM |
|---|---|---|---|---|
| 00001506-100507 | 704 | +18.5 | +0.0 | -11.5 |
| 00001607-100507 | 867 | +31.5 | -85.0 | -68.0 |
| 00001609-100507 | 847 | +56.5 | -36.0 | -36.0 |
| 00001658-100507 | 731 | +17.0 | -67.5 | -28.0 |

Participant-level macro F1: {'n': 4, 'mean': 0.22768249956270842, 'std': 0.061464769447138426, 'min': 0.1824175824175824, 'q25': 0.19899970684125898, 'median': 0.20490793887607175, 'q75': 0.2335907315975212, 'max': 0.31849653808110784}  
Participant-level kappa: {'n': 4, 'mean': 0.0, 'std': 0.0, 'min': 0.0, 'q25': 0.0, 'median': 0.0, 'q75': 0.0, 'max': 0.0}  
Bootstrap: {'available': False, 'reason': 'only 4 participants; a participant bootstrap needs more'}

## context

Confusion matrix (rows = reference, columns = predicted): awake, light, deep, rem
```
    163      70       0      14
    128    1536      10     564
      1     166      51     159
      5     223       0      59
```

| stage | precision | recall | F1 | support |
|---|---|---|---|---|
| awake | 0.549 | 0.660 | 0.599 | 247 |
| light | 0.770 | 0.686 | 0.726 | 2238 |
| deep | 0.836 | 0.135 | 0.233 | 377 |
| rem | 0.074 | 0.206 | 0.109 | 287 |

Predicted share: {'awake': 0.09431565576373452, 'light': 0.6335344553826612, 'deep': 0.0193712289615751, 'rem': 0.2527786598920292}  
Reference share: {'awake': 0.07843759923785329, 'light': 0.7107018100984439, 'deep': 0.1197205462051445, 'rem': 0.09114004445855828}  
Never predicted: []; Deep over-predicted: False

Per-night error (predicted - reference, minutes):

| night | epochs | TST | Deep | REM |
|---|---|---|---|---|
| 00001506-100507 | 704 | -24.5 | +2.5 | +36.0 |
| 00001607-100507 | 867 | +5.0 | -57.0 | -35.5 |
| 00001609-100507 | 847 | -1.0 | -36.0 | +60.0 |
| 00001658-100507 | 731 | -4.5 | -67.5 | +194.0 |

Participant-level macro F1: {'n': 4, 'mean': 0.39543634136881106, 'std': 0.07684825894225909, 'min': 0.2803766233766234, 'q25': 0.3915834409462605, 'median': 0.4307119994525792, 'q75': 0.43456489987512975, 'max': 0.43994474319346233}  
Participant-level kappa: {'n': 4, 'mean': 0.18150432186046622, 'std': 0.08755395960127062, 'min': 0.07430097433243799, 'q25': 0.13830656743075126, 'median': 0.18447666780501593, 'q75': 0.2276744222347309, 'max': 0.28276297749939505}  
Bootstrap: {'available': False, 'reason': 'only 4 participants; a participant bootstrap needs more'}

## pool

Confusion matrix (rows = reference, columns = predicted): awake, light, deep, rem
```
    138      83       0      26
     94    1503      99     542
      3     203       4     167
      1     192       3      91
```

| stage | precision | recall | F1 | support |
|---|---|---|---|---|
| awake | 0.585 | 0.559 | 0.571 | 247 |
| light | 0.759 | 0.672 | 0.712 | 2238 |
| deep | 0.038 | 0.011 | 0.017 | 377 |
| rem | 0.110 | 0.317 | 0.164 | 287 |

Predicted share: {'awake': 0.07494442680215942, 'light': 0.6290885995554144, 'deep': 0.03366147983486821, 'rem': 0.26230549380755797}  
Reference share: {'awake': 0.07843759923785329, 'light': 0.7107018100984439, 'deep': 0.1197205462051445, 'rem': 0.09114004445855828}  
Never predicted: []; Deep over-predicted: False

Per-night error (predicted - reference, minutes):

| night | epochs | TST | Deep | REM |
|---|---|---|---|---|
| 00001506-100507 | 704 | -19.0 | +49.0 | +16.5 |
| 00001607-100507 | 867 | +5.0 | -84.5 | +6.5 |
| 00001609-100507 | 847 | +13.5 | -33.0 | +83.0 |
| 00001658-100507 | 731 | +6.0 | -67.0 | +163.5 |

Participant-level macro F1: {'n': 4, 'mean': 0.3769933860041256, 'std': 0.08801364194814493, 'min': 0.2798379474895473, 'q25': 0.32207291856128917, 'median': 0.37300835863536835, 'q75': 0.4279288260782047, 'max': 0.4821188792562182}  
Participant-level kappa: {'n': 4, 'mean': 0.1419768073221715, 'std': 0.14707755633911673, 'min': 0.03046492893722319, 'q25': 0.06356924851648998, 'median': 0.089843580341951, 'q75': 0.1682511391476325, 'max': 0.3577551396675608}  
Bootstrap: {'available': False, 'reason': 'only 4 participants; a participant bootstrap needs more'}
