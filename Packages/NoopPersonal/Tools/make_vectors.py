#!/usr/bin/env python3
"""Cross-check vectors for NoopPersonal: runs the Monte Carlo simulator's SPEC-v2 logic (sim2.py, final
persistence mode) on generated healthy and ill nights and writes inputs plus the expected verdict as JSON.
NoopPersonalTests/VectorTests.swift must reproduce every expectation exactly.

    python3 make_vectors.py --sim-dir /path/to/sim [--out ../Tests/NoopPersonalTests/Resources/vectors.json]

Needs numpy and the simulator folder (sim.py + sim2.py). The generator is deterministic (fixed seeds).
"""
import argparse, datetime, json, os, sys
import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument('--sim-dir', default=os.environ.get('NOOP_SIM_DIR', '/tmp/claude-0/s/391745118787/scratchpad/sim'))
ap.add_argument('--out', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Tests', 'NoopPersonalTests', 'Resources', 'vectors.json'))
ap.add_argument('--length', type=int, default=150)
args = ap.parse_args()
sys.path.insert(0, args.sim_dir)
import sim, sim2  # noqa: E402

W0 = sim.W0
TH = sim2.TH2_FINAL
base_P = dict(sim.BASE)
HIGHVAR = dict(base_P, hrv_sd=0.12, hrv_phi=0.6, rhr_sd=2.5, rhr_phi=0.6, rr_sd=0.7, skin_sd=0.3, tail_df=4, rho=-0.8, journal=0.4, high_cause_p=0.0)

CONFIGS = [  # name, params, illness kind, ill_force, N, seed
    ('healthy_base', base_P, None, None, 2, 11),
    ('healthy_highvar', HIGHVAR, None, None, 4, 12),
    ('ill_spec9', base_P, 'spec9', None, 6, 13),
    ('ill_broad', base_P, 'broad', None, 4, 14),
    ('ill_high_unexplained', dict(base_P, ill_force='high'), 'spec9', 'high', 3, 15),
    ('ill_hypo', dict(base_P, ill_force='hypo'), 'spec9', 'hypo', 2, 16),
    ('ill_highvar', HIGHVAR, 'broad', None, 4, 17),
]


def reasons_for(i, t, D, S, X, V):
    """Mirror of DayVerdictResolver's ordered attribution, computed from the simulator's arrays."""
    ch = float(S['charge'][i, t]); tst = float(S['tst'][i, t])
    low = ch < 34
    lvl = 2.0 if ch >= 67 else (1.0 if ch >= 34 else 0.5)
    r = []; corrob = []
    if low:
        if t >= 1 and float(S['charge'][i, t - 1]) < 50: corrob.append('yesterday_charge_lt_50')
        if int(V['Q'][i, t]) >= 1 or int(sim2.lev(X['k_z'], X['k_d'], sim2.TH2['skin'])[i, t]) >= 1: corrob.append('non_autonomic_watch')
        if tst < 5.0: corrob.append('very_short_sleep')
        if bool(X['susp'][i, t]): corrob.append('autonomic_trend_suppressed')
        if corrob: lvl = 0.0; r.append('1_low_easy')
        else: lvl = 0.5; r.append('1_low_easy_soft')
    down = []
    if tst < 5.0: down.append('3a_very_short_sleep')
    if bool(V['r3b'][i, t]): down.append('3b_autonomic_trend')
    if down:
        new = lvl - 1 if lvl >= 1 else 0.0
        if new != lvl: lvl = new; r.append(down[0])
    for cond, name in [(tst < 6.0, '3a_short_sleep_cap'), (bool(V['r3c'][i, t]), '3c_load_sharp_rise'),
                       (bool(V['r3d'][i, t]), '3d_glucose'), (bool(V['r3e'][i, t]), '3e_resp_thermal')]:
        if cond and lvl > 1: lvl = 1.0; r.append(name)
    if bool(V['held'][i, t]):
        target = min(lvl, 1.0) if ch >= 80 else 0.0
        if target < lvl: lvl = target; r.append('2_heads_up_charge_ge_80' if ch >= 80 else '2_heads_up')
    return lvl, r, corrob


def num(x):
    x = float(x)
    return None if x != x else x


out = {'w0': W0, 'start_day': '2025-01-01', 'series': []}
start = datetime.date(2025, 1, 1)
L = args.length
n_checked = 0
for name, P, kind, force, N, seed in CONFIGS:
    D = sim.gen(P, N, seed, illness=kind)
    # sim.py quirk: ill_force='hypo' sets hypo=True AFTER night_l1_n was drawn, so those nights have a hypo but
    # zero events. A night hypo is at least one L1 event; patch the count so both sides see the same nights.
    D['night_l1_n'] = np.where(D['hypo'] & (D['night_l1_n'] == 0), 1, D['night_l1_n'])
    S = sim.spec_stats(D)
    X = sim2.v2_stats(D, S, TH)
    V = sim2.verdict2(D, S, X, TH)
    kz = sim2.lev(X['k_z'], X['k_d'], TH['skin'])
    for i in range(N):
        s = {'name': f'{name}#{i}', 'length': L}
        s['days'] = [(start + datetime.timedelta(days=t)).isoformat() for t in range(L)]
        s['charge'] = [num(S['charge'][i, t]) for t in range(L)]
        s['hrv'] = [num(D['hrv'][i, t]) for t in range(L)]
        s['rhr'] = [num(D['rhr'][i, t]) for t in range(L)]
        s['rr'] = [num(D['rr'][i, t]) for t in range(L)]
        s['skin'] = [num(D['skin'][i, t]) for t in range(L)]
        s['tst_min'] = [num(D['tst'][i, t] * 60.0) for t in range(L)]
        s['effort'] = [num(D['effort'][i, t]) for t in range(L)]
        s['late_prev'] = [bool(D['late'][i, t - 1]) if t >= 1 else False for t in range(L)]
        s['alcohol'] = [bool(D['logged'][i, t]) for t in range(L)]
        s['carbs'] = [bool(D['high_cause'][i, t]) for t in range(L)]
        s['cgm_ok'] = [bool(D['cgm_ok'][i, t]) for t in range(L)]
        s['night_l1'] = [int(D['night_l1_n'][i, t] * D['hypo'][i, t]) for t in range(L)]
        s['night_l2'] = [int(D['l2'][i, t]) for t in range(L)]
        s['night_high'] = [bool(D['high'][i, t]) for t in range(L)]
        s['day_l1'] = [int(D['day_l1'][i, t]) for t in range(L)]
        s['day_l2'] = [int(D['day_l2'][i, t]) for t in range(L)]
        e = {k: [] for k in ['level', 'held', 'ill', 'A', 'Q', 'K', 'susp', 'reasons', 'corrob', 'conf_auto', 'ratio', 'held_prev']}
        for t in range(W0, L):
            lvl, r, corrob = reasons_for(i, t, D, S, X, V)
            assert abs(lvl - float(V['final'][i, t])) < 1e-12, (name, i, t, lvl, V['final'][i, t], r)
            e['level'].append(lvl); e['held'].append(bool(V['held'][i, t])); e['ill'].append(bool(V['ill'][i, t]))
            e['A'].append(int(V['A'][i, t])); e['Q'].append(int(V['Q'][i, t])); e['K'].append(int(V['K'][i, t]))
            e['susp'].append(bool(X['susp'][i, t])); e['reasons'].append(r); e['corrob'].append(corrob)
            e['conf_auto'].append(bool(V['conf_auto'][i, t])); e['held_prev'].append(bool(V['held'][i, t - 1])); e['ratio'].append(num(S['ratio'][i, t]))
            n_checked += 1
        s['expect'] = e
        out['series'].append(s)
os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
json.dump(out, open(args.out, 'w'), separators=(',', ':'))
heads = sum(sum(s['expect']['held']) for s in out['series'])
print(f'wrote {args.out}: {len(out["series"])} series, {n_checked} judged days, {heads} heads-up days')
