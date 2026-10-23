# Evaluation on the `val` split

Epoch-level agreement with PSG expert scoring, over epochs with usable audio and a scored label.

## Coverage
```json
{
 "epochs": 2839,
 "scored_epochs": 2839,
 "valid_audio_epochs": 2839,
 "evaluated_epochs": 2839,
 "valid_audio_coverage_of_scored": 1.0,
 "scored_epochs_without_usable_audio_by_reason": {}
}
```

## Comparison

| model | macro F1 | kappa | accuracy | epochs |
|---|---|---|---|---|
| majority | 0.213 | 0.000 | 0.742 | 2839 |
| context | 0.474 | 0.286 | 0.722 | 2839 |
| pool | 0.447 | 0.237 | 0.703 | 2839 |

## majority

Confusion matrix (rows = reference, columns = predicted): awake, light, deep, rem
```
      0     211       0       0
      0    2106       0       0
      0     305       0       0
      0     217       0       0
```

| stage | precision | recall | F1 | support |
|---|---|---|---|---|
| awake | 0.000 | 0.000 | 0.000 | 211 |
| light | 0.742 | 1.000 | 0.852 | 2106 |
| deep | 0.000 | 0.000 | 0.000 | 305 |
| rem | 0.000 | 0.000 | 0.000 | 217 |

Predicted share: {'awake': 0.0, 'light': 1.0, 'deep': 0.0, 'rem': 0.0}  
Reference share: {'awake': 0.07432194434660092, 'light': 0.7418104966537513, 'deep': 0.1074321944346601, 'rem': 0.07643536456498767}  
Never predicted: ['awake', 'deep', 'rem']; Deep over-predicted: False

Per-night error (predicted - reference, minutes):

| night | epochs | TST | Deep | REM |
|---|---|---|---|---|
| 00001059-100507 | 452 | +29.0 | +0.0 | +0.0 |
| 00001547-100507 | 698 | +5.5 | -39.0 | -20.5 |
| 00001577-100507 | 852 | +30.0 | -36.0 | -44.5 |
| 00001611-100507 | 837 | +41.0 | -77.5 | -43.5 |

Participant-level macro F1: {'n': 4, 'mean': 0.2731985177845225, 'std': 0.12913801445853232, 'min': 0.19, 'q25': 0.20705832771409305, 'median': 0.21853651547448227, 'q75': 0.28467670554491165, 'max': 0.4657210401891253}  
Participant-level kappa: {'n': 4, 'mean': 0.0, 'std': 0.0, 'min': 0.0, 'q25': 0.0, 'median': 0.0, 'q75': 0.0, 'max': 0.0}  
Bootstrap: {'available': False, 'reason': 'only 4 participants; a participant bootstrap needs more'}

## context

Confusion matrix (rows = reference, columns = predicted): awake, light, deep, rem
```
    113      86       1      11
     86    1816      61     143
      1     175     102      27
      5     194       0      18
```

| stage | precision | recall | F1 | support |
|---|---|---|---|---|
| awake | 0.551 | 0.536 | 0.543 | 211 |
| light | 0.800 | 0.862 | 0.830 | 2106 |
| deep | 0.622 | 0.334 | 0.435 | 305 |
| rem | 0.090 | 0.083 | 0.087 | 217 |

Predicted share: {'awake': 0.07220852412821416, 'light': 0.7999295526593871, 'deep': 0.057766819302571326, 'rem': 0.0700951039098274}  
Reference share: {'awake': 0.07432194434660092, 'light': 0.7418104966537513, 'deep': 0.1074321944346601, 'rem': 0.07643536456498767}  
Never predicted: []; Deep over-predicted: False

Per-night error (predicted - reference, minutes):

| night | epochs | TST | Deep | REM |
|---|---|---|---|---|
| 00001059-100507 | 452 | +5.0 | +0.0 | +14.0 |
| 00001547-100507 | 698 | -18.0 | -39.0 | -16.0 |
| 00001577-100507 | 852 | -9.0 | +7.5 | -29.0 |
| 00001611-100507 | 837 | +25.0 | -39.0 | +22.0 |

Participant-level macro F1: {'n': 4, 'mean': 0.5133214777962165, 'std': 0.23188274964108463, 'min': 0.26783984041037334, 'q25': 0.3572362109784213, 'median': 0.49840791654382544, 'q75': 0.6544931833616205, 'max': 0.7886302376868415}  
Participant-level kappa: {'n': 4, 'mean': 0.27852898356918143, 'std': 0.2196341377448994, 'min': 0.03041212539659055, 'q25': 0.12534027724437835, 'median': 0.3075082838342305, 'q75': 0.4606969901590336, 'max': 0.46868724121167415}  
Bootstrap: {'available': False, 'reason': 'only 4 participants; a participant bootstrap needs more'}

## pool

Confusion matrix (rows = reference, columns = predicted): awake, light, deep, rem
```
     97      93       0      21
     78    1789      97     142
      1     240      57       7
      8     149       8      52
```

| stage | precision | recall | F1 | support |
|---|---|---|---|---|
| awake | 0.527 | 0.460 | 0.491 | 211 |
| light | 0.788 | 0.849 | 0.817 | 2106 |
| deep | 0.352 | 0.187 | 0.244 | 305 |
| rem | 0.234 | 0.240 | 0.237 | 217 |

Predicted share: {'awake': 0.06481155336386052, 'light': 0.7999295526593871, 'deep': 0.05706234589644241, 'rem': 0.07819654808030997}  
Reference share: {'awake': 0.07432194434660092, 'light': 0.7418104966537513, 'deep': 0.1074321944346601, 'rem': 0.07643536456498767}  
Never predicted: []; Deep over-predicted: False

Per-night error (predicted - reference, minutes):

| night | epochs | TST | Deep | REM |
|---|---|---|---|---|
| 00001059-100507 | 452 | -1.0 | +0.0 | +14.5 |
| 00001547-100507 | 698 | -2.0 | -36.5 | -6.0 |
| 00001577-100507 | 852 | -9.0 | -31.0 | -33.5 |
| 00001611-100507 | 837 | +25.5 | -4.0 | +27.5 |

Participant-level macro F1: {'n': 4, 'mean': 0.48767415921774937, 'std': 0.15428759513321588, 'min': 0.3856653954446785, 'q25': 0.3980630115410366, 'median': 0.4246075088532306, 'q75': 0.5142186565299434, 'max': 0.7158162237198576}  
Participant-level kappa: {'n': 4, 'mean': 0.23889732827766239, 'std': 0.12217800161069049, 'min': 0.12862269185021635, 'q25': 0.14586129147866317, 'median': 0.21845545692273244, 'q75': 0.3114914937217317, 'max': 0.3900557074149683}  
Bootstrap: {'available': False, 'reason': 'only 4 participants; a participant bootstrap needs more'}
