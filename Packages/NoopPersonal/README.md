# NoopPersonal

Pure Swift (Foundation only, builds and tests on Linux) logic for the personal "How am I today" (Overall) and
"How to run my day" features of NOOP, as specified in SPEC v2. The app maps its own models onto the small input
types here (`NightRecord`, `GlucoseReading`, `PersonProfile`, ...) and words the output itself.

## Scope

- Robust baselines (median / 1.4826 x MAD, sigma floors, 28-day window, quality gates) and per-night signal flags
  (HRV, RHR, RR, skin temperature) grouped into families; autonomic 7-night trend.
- Context: sleep length, training load (TRIMP, acute / chronic), CGM maths (5-min grid, 20-min gap rule,
  consensus hypo events with the 15-minute end rule, night coverage, compression note, night-high heuristic,
  single-day and graded 14-day TIR, latest value and trend).
- Confounders (one night only), the training verdict resolver, the illness heads-up with hysteresis, domain
  statuses, day guidance (Effort band, sleep target, glucose summary, nutrition ranges), and `Replay` for the
  in-app "judge my last 90 days" diagnostic.
- `StrapSpo2` (display only) and `DoseLanguageLint`, a guard the app runs over its string catalog.

Output is keys and numbers only. There is no user-facing text, no bedtime clock (the app uses WindDownNudge) and
no function named `dayString`.

## Not a medical device

NOOP is not a medical device. This package never produces an insulin or carbohydrate dose, never changes a
therapy setting, never claims a diagnosis and never says a hypo was "ruled out" (a CGM cannot see level-3 hypos).
The illness output is a "heads-up", not a detection; mild illness is expected to be missed often. Carbohydrate
figures are general sports-nutrition ranges per kilogram and must be shown with "not a basis for insulin dosing".

## Calibration

Thresholds are literature- and simulation-calibrated, not yet replayed on a user's own history (use `Replay`).
Key sources: Plews / Buchheit (HRV-guided training, smallest worthwhile change = 0.5 SD of ln RMSSD),
Battelino et al. 2023 (CGM events: >= 15 min, TIR / TBR targets), Morton et al. 2018 (protein 1.6-2.2 g/kg),
ACSM / AND / DC 2016 (carbohydrate g/kg by training volume), Mifflin-St Jeor (energy), EFSA (total water).
The acute / chronic load ratio of 2.0 is a simulation-calibrated heuristic on the TRIMP scale, not a validated
injury threshold. The illness rules (Route A / Route B persistence) were tuned with a Monte Carlo simulation
(false alarms <= 1 per 90 days, ~77 % of a simulated moderate illness flagged by day 2).

## Cross-check

`Tools/make_vectors.py` runs the simulator's SPEC v2 logic (`sim2.py`, final persistence mode) on generated
healthy and ill nights and writes `Tests/NoopPersonalTests/Resources/vectors.json`; `VectorTests` must reproduce
every expected level, heads-up flag and reason list exactly.
