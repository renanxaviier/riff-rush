"""Gerador automático de charts para o Riff Rush (formato Clone Hero .chart) — versão 2.

Cada música é analisada antes de virar chart; a grade não é só o BPM:

  1. Andamento: rastreia as batidas (BPM por batida, acompanha músicas tocadas ao vivo).
  2. Compasso: acha o "1" de cada compasso (bumbo + troca de acorde) e alinha os compassos.
  3. Estrutura: compara os compassos entre si (cromas + timbre) para achar as partes
     e dá nome a elas: Intro, Verse, Chorus, Solo, Outro.
  4. Notas: ataques da faixa da melodia quantizados na grade 1/4, 1/8, 1/12, 1/16, 1/24
     ou 1/32 — cada batida escolhe binária ou de tercina conforme o que toca nela.
  5. Altura: estima a nota de cada ataque e liga ao traste pelo contorno do riff
     (sobe quando a melodia sobe, desce quando desce, mesma nota = mesma cor;
     riffs que se repetem usam as mesmas cores).
  6. Regras do chart:
       - Resolution 192; pelo menos 2000 ms de silêncio antes da primeira nota
         (se a música começa logo, o áudio ganha silêncio no começo).
       - Acordes de 2 ou 3 notas em formas confortáveis; nunca 5; nada de Verde+Laranja.
       - Nota a até 1/12 (64 ticks) da anterior vira HOPO, exceto acordes e mesmo traste.
         Sequências rápidas palhetadas recebem Strum forçado; tapping (só no Solo) vira Tap.
       - Sustain só se a nota soar 200 ms ou mais, terminando 70 ms (mín. 40) antes da próxima.
       - Notas abertas ganham respiro depois de sustains coloridos.
       - Star Power: frases de 1/2 a 2 compassos a cada ~16 compassos.
       - Marcadores de seção no [Events].

Com o separador instalado (Guitar Play\\separador), a música é antes dividida em trilhas
pelo Demucs (htdemucs_6s) e o chart sai da GUITARRA isolada; a harmonia sem bateria e voz
lê os acordes. Sem o Demucs, tudo é tirado da mistura.

Uso:
    criar_charts.bat                         (usa o ambiente do separador; pasta importar)
    python criar_charts.py PASTA_OU_ARQUIVOS... [--saida ../songs] [--sem-separar]
Requisitos: Python 3.10+, numpy, scipy e ffmpeg/ffprobe no PATH (+ torch e demucs para separar).
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys

import numpy as np
from scipy.ndimage import maximum_filter1d, median_filter, uniform_filter1d

SR = 22050
N_FFT = 2048
HOP = 256                      # ~11,6 ms por quadro
FPS = SR / HOP
RES = 192                      # ticks por batida (semínima)
ONSET_SHIFT = 0.02             # a detecção adianta ~20 ms; compensamos
AUDIO_EXTS = (".mp3", ".ogg", ".wav", ".flac", ".m4a", ".opus", ".aac", ".wma")

LEAD_IN = 2.0                  # silêncio mínimo antes da primeira nota (s)
HOPO_TICKS = RES // 3          # 1/12 = 64 ticks
SUS_MIN = 0.200                # sustain só a partir de 200 ms
SUS_GAP = 0.070                # respiro ideal antes da próxima nota
SUS_GAP_MIN = 0.040            # respiro mínimo
OPEN_BREATH = 0.120            # respiro entre sustain colorido e nota aberta (s)
SP_EVERY_BARS = 16

# divisões por batida, nome e penalidade (ms): a grade mais simples vence quando o erro é parecido
GRIDS_BIN = [(1, "1/4", 0.0), (2, "1/8", 5.0), (4, "1/16", 11.0), (8, "1/32", 24.0)]
GRIDS_TRI = [(3, "1/12", 9.0), (6, "1/24", 20.0)]
MIN_NOTE_GAP = 0.050           # nada de subdivisão abaixo de 50 ms
LEVELS = ["Expert", "Hard", "Medium", "Easy"]


# ================================================================ áudio

def probe_tags(path):
    try:
        out = subprocess.run(["ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", path],
                             capture_output=True, text=True, check=True).stdout
        tags = {k.lower(): v for k, v in json.loads(out).get("format", {}).get("tags", {}).items()}
    except Exception:
        tags = {}
    base = os.path.splitext(os.path.basename(path))[0]
    title, artist = tags.get("title", ""), tags.get("artist", "")
    if not title:
        if " - " in base:
            artist_guess, title = base.split(" - ", 1)
            artist = artist or artist_guess
        else:
            title = base
    title = re.sub(r"\s*[-(\[]\s*(\d{4}\s*)?remaster(ed)?.*$", "", title, flags=re.I) or title
    artist = artist.replace("/", " & ")
    return title.strip(), artist.strip(), tags.get("album", "").strip(), tags.get("genre", "").strip()


def decode(path):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32).astype(np.float64)


def spectrogram(y):
    pad = np.pad(y, (N_FFT // 2, N_FFT // 2))
    n = 1 + (len(pad) - N_FFT) // HOP
    S = np.empty((n, N_FFT // 2 + 1))
    win = np.hanning(N_FFT)
    step = 4000                                            # em blocos, para não estourar a memória
    for a in range(0, n, step):
        b = min(n, a + step)
        idx = np.arange(N_FFT)[None, :] + HOP * np.arange(a, b)[:, None]
        S[a:b] = np.abs(np.fft.rfft(pad[idx] * win[None, :], axis=1))
    return S                                               # (quadros, bins)


def band_matrix(n_bands=48, fmin=40.0, fmax=10000.0):
    """Filtros triangulares em escala logarítmica (parecido com mel)."""
    freqs = np.fft.rfftfreq(N_FFT, 1 / SR)
    edges = np.geomspace(fmin, fmax, n_bands + 2)
    m = np.zeros((len(freqs), n_bands))
    for b in range(n_bands):
        lo, c, hi = edges[b], edges[b + 1], edges[b + 2]
        up = (freqs - lo) / (c - lo)
        down = (hi - freqs) / (hi - c)
        m[:, b] = np.clip(np.minimum(up, down), 0, None)
    return m


def band_rms(S, fmin, fmax):
    freqs = np.fft.rfftfreq(N_FFT, 1 / SR)
    sel = (freqs >= fmin) & (freqs < fmax)
    return np.sqrt((S[:, sel] ** 2).mean(axis=1))


# ================================================================ ritmo

def onset_envelope(S, fmin=40.0, fmax=10000.0, n_bands=48):
    bands = np.log1p(100 * (S @ band_matrix(n_bands, fmin, fmax)))
    flux = np.maximum(0, np.diff(bands, axis=0, prepend=bands[:1]))
    env = flux.mean(axis=1)
    env = env - uniform_filter1d(env, int(FPS * 0.5))     # tira a tendência lenta
    env = np.maximum(env, 0)
    return np.minimum(env / (np.percentile(env, 99.5) + 1e-9), 1.5)


def track_beats(env, period, tightness=120.0):
    """Rastreador de batidas por programação dinâmica (Ellis, 2007)."""
    n = len(env)
    local = np.convolve(env, np.exp(-0.5 * ((np.arange(-period, period + 1) * 32 / period) ** 2)), "same")
    score = local.copy()
    back = -np.ones(n, dtype=int)
    lo, hi = int(round(period / 2)), int(round(period * 2))
    for t in range(n):
        start, end = max(0, t - hi), t - lo
        if end <= start:
            continue
        prev = np.arange(start, end)
        cand = score[prev] - tightness * (np.log((t - prev) / period)) ** 2
        k = int(np.argmax(cand))
        if cand[k] > 0:
            score[t] = local[t] + cand[k]
            back[t] = prev[k]
    tail = np.arange(max(0, n - int(period * 2)), n)
    t = int(tail[np.argmax(score[tail])])
    beats = []
    while t >= 0:
        beats.append(t)
        t = back[t]
    beats = np.array(beats[::-1], dtype=float)
    while beats[0] - period > 0:
        beats = np.insert(beats, 0, beats[0] - period)
    while beats[-1] + period < n:
        beats = np.append(beats, beats[-1] + period)
    iv = np.diff(beats)
    iv = median_filter(iv, size=7, mode="nearest")
    iv = uniform_filter1d(iv, 5, mode="nearest")
    smooth = beats[0] + np.concatenate([[0], np.cumsum(iv)])
    drift = uniform_filter1d(beats - smooth, 9, mode="nearest")
    return (smooth + drift) / FPS + ONSET_SHIFT           # em segundos


def to_beat(t, beats):
    """Tempo (s) -> posição em batidas (fracionária), interpolando entre as batidas."""
    i = np.searchsorted(beats, t) - 1
    i = int(np.clip(i, 0, len(beats) - 2))
    return i + (t - beats[i]) / (beats[i + 1] - beats[i])


def beat_to_time(b, beats):
    i = int(np.clip(np.floor(b), 0, len(beats) - 2))
    return beats[i] + (b - i) * (beats[i + 1] - beats[i])


def pick_onsets(env, delta=0.06, min_gap=0.05):
    w = int(FPS * 0.04)
    peaks = (env == maximum_filter1d(env, 2 * w + 1)) & (env > uniform_filter1d(env, int(FPS * 0.6)) + delta)
    idx = np.where(peaks)[0]
    out, last = [], -10 ** 9
    for i in idx:
        if i - last >= int(FPS * min_gap):
            out.append(i)
            last = i
    return np.array(out, dtype=int)


def _grid_fit(onset_t, strength, beats):
    per = float(np.median(np.diff(beats)))
    ok = (onset_t > beats[0]) & (onset_t < beats[-1])
    if ok.sum() < 20:
        return 0.0
    tot = 0.0
    for t, st in zip(onset_t[ok], strength[ok]):
        pos = to_beat(t, beats)
        err = abs(pos * 4 - round(pos * 4)) / 4 * per
        tot += st * np.exp(-(err / 0.025) ** 2)
    fit = tot / strength[ok].sum()
    chance = min(0.99, np.sqrt(np.pi) * 0.025 / (per / 4))
    return (fit - chance) / (1 - chance)


def choose_beats(env):
    """Testa vários andamentos candidatos e fica com o que melhor encaixa os ataques."""
    x = env - env.mean()
    ac = np.correlate(x, x, mode="full")[len(x) - 1:]
    lo, hi = int(60 * FPS / 210), int(60 * FPS / 55)
    seg = ac[lo:hi]
    peaks = [i + lo for i in range(1, len(seg) - 1) if seg[i] >= seg[i - 1] and seg[i] > seg[i + 1]]
    peaks = sorted(peaks, key=lambda i: -ac[i])[:6]
    bpms = set()
    for p in peaks:
        b = 60 * FPS / p
        for m in (1.0, 2.0, 0.5):
            if 60 <= b * m <= 200:
                bpms.add(round(b * m, 1))
    onsets = pick_onsets(env, 0.04)
    ot = onsets / FPS + ONSET_SHIFT
    st = env[onsets]
    tested = []
    for b in sorted(bpms):
        beats = track_beats(env, 60 * FPS / b)
        tested.append((_grid_fit(ot, st, beats), b, beats))
    best_fit = max(t[0] for t in tested)
    good = [t for t in tested if t[0] >= best_fit * 0.9]
    prior = lambda bpm: -abs(np.log2(bpm / 120.0))
    fit, bpm, beats = max(good, key=lambda t: prior(60 / np.median(np.diff(t[2]))))
    return beats, fit


# ================================================================ harmonia, compasso e estrutura

def chroma_matrix():
    freqs = np.fft.rfftfreq(N_FFT, 1 / SR)
    m = np.zeros((len(freqs), 12))
    midi = 69 + 12 * np.log2(np.maximum(freqs, 1) / 440)
    for k in np.where((freqs >= 70) & (freqs <= 2500))[0]:
        pc = midi[k] % 12
        lo = int(np.floor(pc)) % 12
        frac = pc - np.floor(pc)
        m[k, lo] += 1 - frac
        m[k, (lo + 1) % 12] += frac
    return m


def beat_features(S, beats):
    """Por batida: croma (12), timbre (16 bandas log), energia e energia grave."""
    C = np.log1p(10 * S @ chroma_matrix())
    B = np.log1p(50 * S @ band_matrix(16, 40, 10000))
    low = band_rms(S, 40, 160)
    full = np.sqrt((S ** 2).mean(axis=1))
    fr = np.clip((beats * FPS).astype(int), 0, len(S) - 1)
    chroma, timbre, energy, lowe = [], [], [], []
    for a, b in zip(fr[:-1], fr[1:]):
        b = max(b, a + 1)
        c = C[a:b].mean(axis=0)
        chroma.append(c / (np.linalg.norm(c) + 1e-9))
        timbre.append(B[a:b].mean(axis=0))
        energy.append(full[a:b].mean())
        lowe.append(low[a:min(b, a + 6)].mean())
    return np.array(chroma), np.array(timbre), np.array(energy), np.array(lowe)


def find_downbeat(chroma, lowe, env_low, beats):
    """Fase do compasso (0..3): onde caem bumbo forte e troca de acorde."""
    nb = len(chroma)
    if nb < 16:
        return 0
    change = np.zeros(nb)
    change[1:] = 1 - (chroma[1:] * chroma[:-1]).sum(axis=1)
    fr = np.clip((beats[:nb] * FPS).astype(int), 0, len(env_low) - 5)
    kick = np.array([env_low[f:f + 4].max() for f in fr])
    z = lambda v: (v - v.mean()) / (v.std() + 1e-9)
    score = z(change) + 0.7 * z(kick) + 0.3 * z(lowe)
    return max(range(4), key=lambda p: score[p::4].mean())


def _centered_cos(F):
    F = F - F.mean(axis=0)
    F = F / (np.linalg.norm(F, axis=1, keepdims=True) + 1e-9)
    return F @ F.T


def find_sections(chroma, timbre, energy, bar_beats, nb, density):
    """Divide a música em partes (novidade na semelhança entre compassos) e dá nome a elas.

    Devolve [(índice do compasso, nome)]."""
    nbar = len(bar_beats)
    if nbar < 12:
        return [(0, "Verse")]
    tz = (timbre - timbre.mean(axis=0)) / (timbre.std(axis=0) + 1e-9)
    feats, bar_e = [], []
    for k, b0 in enumerate(bar_beats):
        b0 = max(0, b0)
        b1 = max(b0 + 1, min(nb, bar_beats[k + 1] if k + 1 < nbar else b0 + 4))
        feats.append(np.concatenate([chroma[b0:b1].mean(axis=0), tz[b0:b1].mean(axis=0) * 0.12]))
        bar_e.append(energy[b0:b1].mean())
    F = np.array(feats)
    bar_e = np.array(bar_e)
    Fz = (F - F.mean(axis=0)) / (F.std(axis=0) + 1e-9)    # cada dimensão vale igual
    Fz[:, 12:] *= 0.5                                      # harmonia pesa mais que timbre
    sim = _centered_cos(Fz)
    L = 4
    kern = np.kron(np.array([[1, -1], [-1, 1]]), np.ones((L, L)))
    g = np.exp(-0.5 * ((np.arange(-L, L) + 0.5) / (L * 0.6)) ** 2)
    kern = kern * np.outer(g, g)
    pad = np.pad(sim, L, mode="edge")
    nov = np.array([(pad[i:i + 2 * L, i:i + 2 * L] * kern).sum() for i in range(nbar)])
    nov = np.maximum(nov, 0)
    le = np.log(bar_e + 1e-6)
    lp = np.pad(le, 2, mode="edge")
    de = np.abs(np.array([lp[i + 2:i + 4].mean() - lp[i:i + 2].mean() for i in range(nbar)]))   # depois vs antes
    nov = nov / (nov.max() + 1e-9) + 0.6 * de / (de.max() + 1e-9)
    cand = [i for i in range(3, nbar - 3) if nov[i] >= nov[max(0, i - 2):i + 3].max()]
    cand.sort(key=lambda i: -(nov[i] + (0.12 if i % 4 == 0 else 0.0) + (0.08 if i % 8 == 0 else 0.0)))
    bounds = [0]
    for i in cand:
        if nov[i] < np.percentile(nov, 40):
            continue
        if all(abs(i - b) >= 4 for b in bounds) and nbar - i >= 4:
            bounds.append(i)
    bounds = sorted(bounds)
    segs = [(bounds[k], bounds[k + 1] if k + 1 < len(bounds) else nbar) for k in range(len(bounds))]

    # partes parecidas = mesmo grupo (refrões repetem harmonia e timbre)
    # semelhança entre partes: a sequência de compassos se repete? (média ao longo da diagonal)
    def seg_sim(i, j):
        (a, b), (c, d) = segs[i], segs[j]
        n = min(b - a, d - c)
        best = -1.0
        for lag in (-1, 0, 1):
            vals = [sim[a + k, c + k + lag] for k in range(n) if 0 <= c + k + lag < nbar]
            if vals:
                best = max(best, float(np.mean(vals)))
        return best * min(1.0, n / max(b - a, d - c) + 0.3)
    S2 = np.array([[seg_sim(i, j) for j in range(len(segs))] for i in range(len(segs))])
    # agrupamento por ligação média; o limiar é relativo à repetição mais forte da música
    ns = len(segs)
    off = [S2[i, j] for i in range(ns) for j in range(ns) if i != j]
    thr = max(0.45, 0.8 * max(off)) if off else 1.0
    groups = [[i] for i in range(ns)]
    while True:
        best = None
        for x in range(len(groups)):
            for y in range(x + 1, len(groups)):
                v = np.mean([S2[i, j] for i in groups[x] for j in groups[y]])
                if v >= thr and (best is None or v > best[0]):
                    best = (v, x, y)
        if best is None:
            break
        _, x, y = best
        groups[x] += groups.pop(y)
    cluster = [0] * ns
    for gi, g in enumerate(groups):
        for i in g:
            cluster[i] = gi
    seg_e = np.array([bar_e[a:b].mean() for a, b in segs])
    seg_d = np.array([density[a:b].mean() for a, b in segs])
    counts = {c: cluster.count(c) for c in set(cluster)}
    repeated = [c for c in counts if counts[c] >= 2]
    mean_e = lambda c: seg_e[[i for i in range(len(segs)) if cluster[i] == c]].mean()
    chorus_c = max(repeated, key=mean_e) if repeated else None
    e_med = float(np.median(seg_e))
    labels = []
    for i, (a, b) in enumerate(segs):
        c = cluster[i]
        if i == 0 and len(segs) > 2 and (seg_e[i] < e_med * 0.95 or b - a <= 8):
            lab = "Intro"
        elif i == len(segs) - 1 and len(segs) > 2:
            lab = "Outro"
        elif c == chorus_c:
            lab = "Chorus"
        elif counts[c] >= 2:
            lab = "Verse"
        elif i >= len(segs) * 0.4 and seg_d[i] >= np.percentile(seg_d, 65) and seg_e[i] >= e_med:
            lab = "Solo"
        elif chorus_c is not None and seg_e[i] >= mean_e(chorus_c) * 0.95:
            lab = "Chorus"
        else:
            lab = "Verse"
        labels.append(lab)
    out = []
    for (a, _), lab in zip(segs, labels):
        if out and out[-1][1] == lab:
            continue
        out.append((a, lab))
    return out


# ================================================================ melodia

_PITCH_CANDS = np.arange(40, 89)                           # E2..E6
_FREQ_K = N_FFT / SR


def pitch_at(S, frame):
    """Nota tocada no ataque (MIDI).

    Usa só o que *entrou* no espectro no ataque (depois menos antes), então baixo e
    acordes que já soavam pesam pouco. Soma de harmônicos, com penalidade para energia
    entre os harmônicos (evita escolher uma oitava acima ou abaixo)."""
    n = len(S)
    a, b = min(n - 1, frame + 2), min(n, frame + 6)
    p0, p1 = max(0, frame - 5), max(1, frame - 1)
    X = np.maximum(0.0, S[a:b].mean(axis=0) - S[p0:p1].mean(axis=0))
    X = np.log1p(X / (np.percentile(X, 95) + 1e-9) * 20)
    peak = lambda k: X[max(0, k - 1):k + 2].max() if 0 <= k < len(X) - 2 else 0.0
    scores = np.zeros(len(_PITCH_CANDS))
    for j, m in enumerate(_PITCH_CANDS):
        f0 = 440 * 2 ** ((m - 69) / 12)
        v = 0.0
        for h in range(1, 6):
            v += peak(int(round(f0 * h * _FREQ_K))) / np.sqrt(h)
            v -= 0.5 * peak(int(round(f0 * (h + 0.5) * _FREQ_K))) / np.sqrt(h)
        scores[j] = v
    j = int(np.argmax(scores))
    conf = (scores[j] - np.median(scores)) / (scores.std() + 1e-9)   # pico destacado = nota clara
    return float(_PITCH_CANDS[j]), float(conf)


def chord_roots(S, beats):
    """Fundamental do acorde a cada meia batida (croma grave/médio x modelos de acorde).

    Em riffs de acordes a "melodia" que a mão faz é o movimento da fundamental; ler isso
    pela harmonia é bem mais estável do que tentar achar uma nota no meio da distorção.
    Devolve (instantes, alturas MIDI contínuas): a sequência sobe e desce pelo menor intervalo."""
    freqs = np.fft.rfftfreq(N_FFT, 1 / SR)
    M = chroma_matrix() * ((freqs >= 55) & (freqs <= 500))[:, None]
    Cl = np.sqrt(S) @ M
    tmpl, roots_of = [], []
    for r in range(12):
        for ivs, w in (((0, 7), 1.0), ((0, 4, 7), 0.95), ((0, 3, 7), 0.95)):
            v = np.zeros(12)
            v[r] = 1.5
            for iv in ivs[1:]:
                v[(r + iv) % 12] = 1.0
            tmpl.append(v / np.linalg.norm(v) * w)
            roots_of.append(r)
    TM = np.array(tmpl)
    half = np.sort(np.concatenate([beats, (beats[:-1] + beats[1:]) / 2]))
    fr = np.clip((half * FPS).astype(int), 0, len(S) - 1)
    pcs = []
    for a, b in zip(fr[:-1], fr[1:]):
        c = Cl[a:max(b, a + 1)].mean(axis=0)
        pcs.append(roots_of[int(np.argmax(TM @ (c / (np.linalg.norm(c) + 1e-9))))])
    pcs = np.array(pcs)
    sm = pcs.copy()                                       # moda de 3: tira trocas de um só pedaço
    for i in range(1, len(pcs) - 1):
        if pcs[i - 1] == pcs[i + 1] != pcs[i]:
            sm[i] = pcs[i - 1]
    contour = np.zeros(len(sm))
    contour[0] = 48 + sm[0]
    for i in range(1, len(sm)):
        d = (sm[i] - sm[i - 1] + 6) % 12 - 6
        v = contour[i - 1] + d
        if v > 66:
            v -= 12
        elif v < 38:
            v += 12
        contour[i] = v
    return half[:-1], contour


# ================================================================ notas

def quantize_onsets(onsets_t, strengths, beats, shift):
    """Cada batida escolhe grade binária (1/8, 1/16, 1/32) ou de tercina (1/12, 1/24)."""
    per_beat = {}
    for t, st in zip(onsets_t, strengths):
        if t < beats[0] or t >= beats[-1]:
            continue
        pos = to_beat(t, beats)
        per_beat.setdefault(int(np.floor(pos)), []).append((pos, st, t))
    out = {}
    for b, items in per_beat.items():
        period = beats[min(b + 1, len(beats) - 1)] - beats[b]

        def snap(fam):
            res, cost = [], 0.0
            for pos, st, t in items:
                best = None
                for div, name, pen in fam:
                    if div > 1 and period / div < MIN_NOTE_GAP:
                        continue
                    q = round(pos * div) / div
                    err = abs(q - pos) * period * 1000
                    if best is None or err + pen < best[0]:
                        best = (err + pen, q, name, err)
                cost += best[0] * st
                res.append((best[1], best[2], best[3], st, t))
            return cost, res
        cb, rb = snap(GRIDS_BIN)
        ct, rt = snap(GRIDS_BIN[:1] + GRIDS_TRI)
        res = rt if ct < cb * 0.85 else rb                 # tercina só quando claramente melhor
        for q, name, err, st, t in res:
            if err > 1000 * period / 8 + 30:               # longe demais de qualquer grade
                continue
            tick = int(round((q + shift) * RES))
            if tick not in out or out[tick]["strength"] < st:
                out[tick] = {"tick": tick, "grid": name, "strength": float(st), "t": t}
    return [out[k] for k in sorted(out)]


def ring_time(rms_m, frame, next_frame):
    """Quanto tempo a nota soa (s): até a energia cair à metade ou a próxima nota chegar."""
    a = frame + 2
    if a + 4 > len(rms_m):
        return 0.0
    level0 = rms_m[a:a + 4].mean()
    k = a + 4
    end = min(next_frame, len(rms_m))
    while k < end and rms_m[k] > level0 * 0.5:
        k += 1
    return (k - frame) / FPS


class Mapper:
    """Liga a altura das notas aos trastes, janela por janela (2 compassos), lembrando dos riffs."""

    def __init__(self):
        self.memory = []          # [(ritmo, alturas relativas, trastes)]
        self.prev_center = 2.0
        self.prev_mean = None

    @staticmethod
    def _groups(pitches):
        groups = []
        for p in sorted(set(pitches)):
            if groups and p - groups[-1][-1] <= 0.6:
                groups[-1].append(p)
            else:
                groups.append([p])
        return groups

    def _recall(self, rhythm, rel):
        for r2, rel2, frets in self.memory:
            if r2 == rhythm:
                same = sum(a == b for a, b in zip(rel, rel2))
                if same >= 0.75 * len(rel):
                    return frets
        return None

    def map_window(self, win, start_tick):
        if not win:
            return
        pitches = [n["pitch"] for n in win]
        lo = min(pitches)
        rhythm = tuple(n["tick"] - start_tick for n in win)
        rel = tuple(int(round(p - lo)) for p in pitches)
        frets = self._recall(rhythm, rel)
        if frets is not None:                              # riff repetido: mesmas cores
            for n, f in zip(win, frets):
                n["fret"] = f
            self._advance(win)
            return
        groups = self._groups(pitches)
        rank = {p: gi for gi, g in enumerate(groups) for p in g}
        if len(groups) <= 5:
            steps = [0]                                    # salto grande (> 4 semitons) pula um traste se couber
            for g0, g1 in zip(groups, groups[1:]):
                steps.append(steps[-1] + (2 if g1[0] - g0[-1] > 4.5 else 1))
            while steps[-1] > 4:
                big = max(range(1, len(steps)), key=lambda i: steps[i] - steps[i - 1])
                for i in range(big, len(steps)):
                    steps[i] -= 1
            span = steps[-1]
            target = self.prev_center
            if self.prev_mean is not None:                 # a janela sobe/desce junto com a melodia
                target += float(np.clip((np.mean(pitches) - self.prev_mean) / 3.0, -1.5, 1.5))
            lo_f = int(round(np.clip(target - span / 2.0, 0, 4 - span)))
            for n in win:
                n["fret"] = lo_f + steps[rank[n["pitch"]]]
        else:
            # muitas alturas: segue o contorno nota a nota, repetindo a cor das alturas já vistas
            seen = {}
            f = int(round(np.clip(self.prev_center, 0, 4)))
            prev_p = None
            for n in win:
                g = rank[n["pitch"]]
                if g in seen:
                    f = seen[g]
                elif prev_p is None:
                    f = int(round(g / (len(groups) - 1) * 4))
                else:
                    d = n["pitch"] - prev_p
                    step = 0 if abs(d) < 0.6 else (1 if abs(d) <= 4.5 else 2)
                    f = int(np.clip(f + np.sign(d) * step, 0, 4))
                seen.setdefault(g, f)
                n["fret"] = f
                prev_p = n["pitch"]
        self.memory.append((rhythm, rel, [n["fret"] for n in win]))
        self._advance(win)

    def _advance(self, win):
        self.prev_center = float(np.mean([n["fret"] for n in win]))
        self.prev_mean = float(np.mean([n["pitch"] for n in win]))


def build_expert(S, env_m, env_low, rms_m, beats, shift, bar_ticks, section_at, S_root=None):
    """Notas do Expert com traste, acorde, duração e notas abertas.

    S/env_m/rms_m vêm da trilha que vira chart (a guitarra separada, quando há);
    S_root é o espectro usado para ler os acordes (guitarra + baixo + teclas)."""
    onsets = pick_onsets(env_m, 0.06, MIN_NOTE_GAP)
    rms_all = np.sqrt((S ** 2).mean(axis=1))
    rms_n = rms_all / (np.percentile(rms_all, 98) + 1e-9)
    keep = [f for f in onsets if rms_n[f] >= 0.08]
    ts = np.array([f / FPS + ONSET_SHIFT for f in keep])
    st = np.array([env_m[f] for f in keep])
    notes = quantize_onsets(ts, st, beats, shift)
    if not notes:
        return []
    root_t, root_c = chord_roots(S if S_root is None else S_root, beats)
    for n in notes:
        f = int(round((n["t"] - ONSET_SHIFT) * FPS))
        n["frame"] = f
        n["lead"], n["conf"] = pitch_at(S, f)
        k = int(np.clip(np.searchsorted(root_t, n["t"] + 0.03) - 1, 0, len(root_c) - 1))
        n["root"] = float(root_c[k])
        n["low"] = float(env_low[f:f + 4].max()) if f < len(env_low) else 0.0
        n["section"] = section_at(n["tick"])
        n["open"] = False
    # solo e frases claramente melódicas seguem a nota; riffs de acorde seguem a fundamental
    leads = [n["lead"] for n in notes]
    for i in range(1, len(notes) - 1):                    # tira saltos isolados (erro de leitura)
        a, b, c = leads[i - 1], leads[i], leads[i + 1]
        if abs(a - c) <= 2 and abs(b - a) > 7 and abs(b - c) > 7:
            notes[i]["lead"] = a

    # trastes por janela de 2 compassos (pausa longa também fecha a janela)
    mapper = Mapper()

    def flush(win, start):
        confs = [n["conf"] for n in win]
        lead_rng = max(n["lead"] for n in win) - min(n["lead"] for n in win)
        melodic = win[0]["section"] == "Solo" or (np.median(confs) >= 2.7 and lead_rng <= 19)
        for n in win:
            n["pitch"] = n["lead"] if melodic else n["root"]
            n["melodic"] = melodic
        mapper.map_window(win, start)

    win, win_key, win_start = [], None, 0
    for n in notes:
        bar_idx = max(0, int(np.searchsorted(bar_ticks, n["tick"], side="right") - 1))
        key = bar_idx // 2
        if win and (key != win_key or n["tick"] - win[-1]["tick"] > 2 * RES):
            flush(win, win_start)
            win = []
        if not win:
            win_start = int(bar_ticks[min(key * 2, len(bar_ticks) - 1)])
            if win_start > n["tick"]:
                win_start = int(bar_ticks[bar_idx])
        win_key = key
        win.append(n)
    if win:
        flush(win, win_start)

    for i, n in enumerate(notes):
        nf = notes[i + 1]["frame"] if i + 1 < len(notes) else n["frame"] + int(FPS * 4)
        n["ring"] = ring_time(rms_m, n["frame"], nf)

    # acordes: acentos fortes com grave junto (acorde de força); 3 notas só nos maiores
    s_arr = np.array([n["strength"] for n in notes])
    l_arr = np.array([n["low"] for n in notes])
    s_cut, s_top = np.percentile(s_arr, 85), np.percentile(s_arr, 97)
    l_cut = np.percentile(l_arr, 60)
    for i, n in enumerate(notes):
        n["chord"] = [n["fret"]]
        if n["section"] == "Solo" or n["strength"] < s_cut or n["low"] < l_cut or n["tick"] % RES:
            continue
        gap_prev = n["tick"] - notes[i - 1]["tick"] if i > 0 else 10 ** 6
        gap_next = notes[i + 1]["tick"] - n["tick"] if i + 1 < len(notes) else 10 ** 6
        fast = min(gap_prev, gap_next) < RES // 2
        f = n["fret"]
        if n["strength"] >= s_top and not fast and n["tick"] % (4 * RES) == 0:
            lo_f = int(np.clip(f - 1, 0, 2))
            n["chord"] = [lo_f, lo_f + 1, lo_f + 2]       # tríade em trastes vizinhos
        else:
            d = 1 if fast else 2                           # rápido: vizinhos; lento: forma de power chord
            other = f + d if f + d <= 4 else f - d
            n["chord"] = sorted({f, other})

    # notas abertas: "chug" na fundamental mais comum da música (corda solta), rápido e com grave forte
    tonic = np.bincount([int(n["root"]) % 12 for n in notes], minlength=12).argmax()
    l_hi = np.percentile(l_arr, 75)
    runs = []
    i = 0
    while i < len(notes):
        j = i
        while j + 1 < len(notes) and notes[j + 1]["tick"] - notes[j]["tick"] <= RES // 2 \
                and int(notes[j + 1]["root"]) == int(notes[i]["root"]):
            j += 1
        run = notes[i:j + 1]
        if (len(run) >= 6 and int(run[0]["root"]) % 12 == tonic and not run[0]["melodic"]
                and all(len(x["chord"]) == 1 and x["section"] != "Solo" for x in run)
                and np.median([x["low"] for x in run]) >= l_hi):
            runs.append(run)
        i = j + 1
    budget = int(0.06 * len(notes))                        # abertas são tempero: no máximo ~6% das notas
    for run in sorted(runs, key=lambda r: -np.median([x["low"] for x in r])):
        if budget < len(run) - 1:
            continue
        for x in run[:-1]:                                 # a última volta para a cor (respiro)
            x["open"] = True
        budget -= len(run) - 1
    return notes


def thin(notes, level):
    """Fácil/Médio/Difícil: tira subdivisões finas e notas fracas, limita acordes e trastes."""
    if level == "Expert":
        return [dict(n, chord=list(n["chord"])) for n in notes]
    s = np.array([n["strength"] for n in notes])
    p = lambda q: float(np.percentile(s, q))
    out, last = [], -10 ** 9
    for n in notes:
        tick, st = n["tick"], n["strength"]
        sub = tick % RES
        on_beat, on_8th = sub == 0, sub % (RES // 2) == 0
        on_trip = sub % (RES // 3) == 0
        if level == "Hard":
            if not (on_8th or (on_trip and n["grid"] == "1/12")) or (not on_beat and st < p(25)):
                continue
            min_gap = RES // 3
        elif level == "Medium":
            if not on_8th or (not on_beat and st < p(60)) or st < p(15):
                continue
            min_gap = RES // 2
        else:
            if not on_beat or st < p(30):
                continue
            min_gap = RES
        if tick - last < min_gap:
            continue
        m = dict(n)
        f = n["fret"]
        if level == "Hard":
            ch = list(n["chord"])
            if len(ch) > 2:
                ch = [ch[0], ch[0] + 2]
            m["chord"] = ch
        elif level == "Medium":                            # 4 trastes, contorno preservado
            m["fret"] = min(3, int(f * 0.75 + 0.5))
            m["chord"] = [m["fret"]]
            if len(n["chord"]) > 1 and tick % (2 * RES) == 0 and st > p(92):
                base = min(m["fret"], 2)
                m["chord"] = [base, base + 1]
            m["open"] = False
        else:                                              # Fácil: 3 trastes, sem acordes
            m["fret"] = int(f * 0.5 + 0.5)
            m["chord"] = [m["fret"]]
            m["open"] = False
        out.append(m)
        last = tick
    return out


# máximo de notas em qualquer janela de 2 s (tocável numa tela de celular)
DENSITY_CAP = {"Expert": 12, "Hard": 8, "Medium": 5, "Easy": 3}


def cap_density(notes, level, tick_time):
    """Limita a densidade: guarda as notas mais importantes (fortes, no tempo, acordes)
    e tira as que estourariam o limite em qualquer janela de 2 segundos."""
    if not notes:
        return notes
    cap = DENSITY_CAP[level]
    times = np.array([tick_time(n["tick"]) for n in notes])

    def prio(i):
        n = notes[i]
        p = n["strength"]
        if n["tick"] % RES == 0:
            p += 0.5
        if n["tick"] % (4 * RES) == 0:
            p += 0.3
        if len(n["chord"]) > 1:
            p += 0.3
        if n.get("ring", 0) >= SUS_MIN:
            p += 0.2
        return p
    order = sorted(range(len(notes)), key=lambda i: -prio(i))
    kept = []                                              # tempos aceitos, ordenados
    import bisect
    keep = np.zeros(len(notes), dtype=bool)
    for i in order:
        t = times[i]
        lo = bisect.bisect_left(kept, t - 2.0)
        hi = bisect.bisect_right(kept, t + 2.0)
        # pior janela de 2 s que contém t
        ok = True
        win = kept[lo:hi]
        for a in range(len(win)):
            if win[a] > t:
                break
            cnt = bisect.bisect_right(win, win[a] + 2.0) - a
            if t <= win[a] + 2.0 and cnt + 1 > cap:
                ok = False
                break
        if ok:
            cnt = bisect.bisect_right(win, t + 2.0) - bisect.bisect_left(win, t)
            if cnt + 1 > cap:
                ok = False
        if ok:
            bisect.insort(kept, t)
            keep[i] = True
    return [n for i, n in enumerate(notes) if keep[i]]


def finish_track(notes, level, tick_time, time_to_tick, median_strength):
    """Sustains com respiro, respiro das notas abertas, HOPO natural, strum forçado e tap."""
    for i, n in enumerate(notes):
        n["tap"] = False
        n["sus"] = 0
        t0 = tick_time(n["tick"])
        nxt = tick_time(notes[i + 1]["tick"]) if i + 1 < len(notes) else t0 + 8.0
        if n["ring"] < SUS_MIN or n["open"]:
            continue
        end = min(t0 + n["ring"], nxt - SUS_GAP)
        if end - t0 < SUS_MIN:                             # aperta até o respiro mínimo
            end = min(t0 + n["ring"], nxt - SUS_GAP_MIN)
        if i + 1 < len(notes) and notes[i + 1]["open"]:    # nota aberta logo depois: mais respiro
            end = min(end, nxt - OPEN_BREATH)
        if end - t0 < SUS_MIN:
            continue
        end_tick = int(np.floor(time_to_tick(end) / (RES / 4)) * (RES / 4))   # fim na grade de 1/16, para baixo
        if end_tick <= n["tick"]:
            continue
        if tick_time(end_tick) - t0 >= SUS_MIN - 0.005 and nxt - tick_time(end_tick) >= SUS_GAP_MIN - 0.001:
            n["sus"] = end_tick - n["tick"]

    # HOPO natural (regra do Clone Hero): nota simples a <= 64 ticks da anterior, em outro traste
    for i, n in enumerate(notes):
        n["hopo"] = False
        n["force"] = False
        if i == 0 or len(n["chord"]) > 1 or n["open"]:
            continue
        prev = notes[i - 1]
        frets_prev = [7] if prev["open"] else prev["chord"]
        if n["tick"] - prev["tick"] <= HOPO_TICKS and n["fret"] not in frets_prev:
            n["hopo"] = True

    # trechos rápidos: palhetado (ataques fortes e parelhos) -> strum forçado; legato com saltos no solo -> tap
    i = 0
    while i < len(notes):
        j = i
        while j + 1 < len(notes) and notes[j + 1]["tick"] - notes[j]["tick"] <= HOPO_TICKS \
                and len(notes[j + 1]["chord"]) == 1 and not notes[j + 1]["open"]:
            j += 1
        run = notes[i:j + 1]
        if len(run) >= 4 and all(len(n["chord"]) == 1 and not n["open"] for n in run):
            st = np.array([n["strength"] for n in run])
            picked = st.min() >= 0.6 * np.median(st) and np.median(st) >= median_strength
            jumps = np.mean([abs(a["pitch"] - b["pitch"]) for a, b in zip(run, run[1:])])
            tapping = (level == "Expert" and run[0]["section"] == "Solo" and len(run) >= 6
                       and np.median(st) < 0.75 * median_strength and jumps >= 4)
            for n in run:
                if tapping:
                    n["tap"] = True
                elif picked and n["hopo"]:
                    n["force"] = True                      # N 5 inverte o HOPO natural -> strum
        i = j + 1
    return notes


def star_phrases(expert, bar_ticks, sections):
    """Frases de Star Power de 1/2 a 2 compassos, uma a cada ~16 compassos, onde há notas."""
    if len(expert) < 16:
        return []
    ticks = np.array([n["tick"] for n in expert])
    chorus = [(t, sections[k + 1][0] if k + 1 < len(sections) else 10 ** 9)
              for k, (t, lab) in enumerate(sections) if lab == "Chorus"]
    first_bar = max(0, int(np.searchsorted(bar_ticks, ticks[0], side="right")) - 1)
    out = []
    b = first_bar + 4
    while b < len(bar_ticks) - 1:
        best = None
        for bb in range(max(first_bar, b - 3), min(len(bar_ticks) - 1, b + 4)):
            start = int(bar_ticks[bb])
            for length in (2 * RES, 4 * RES, 8 * RES):    # 1/2, 1 e 2 compassos
                cnt = int(((ticks >= start) & (ticks < start + length)).sum())
                if cnt < 3:
                    continue
                score = min(cnt, 8) - 0.5 * (length // (4 * RES)) - 0.25 * abs(bb - b)
                if any(a <= start < z for a, z in chorus):
                    score += 1.5
                if best is None or score > best[0]:
                    best = (score, start, length)
                break                                     # basta o menor tamanho com notas suficientes
        if best:
            out.append((best[1], best[2]))
            end_bar = int(np.searchsorted(bar_ticks, best[1] + best[2]))
            b = max(b, end_bar) + SP_EVERY_BARS - 1
        else:
            b += 2
    return out


# ================================================================ separação (Demucs)

STEMS = ["drums", "bass", "other", "vocals", "guitar", "piano"]
_MODEL = None


def separate(path, cache_root):
    """Separa a música em 6 trilhas com o Demucs (htdemucs_6s).

    Devolve {trilha: sinal mono 22050 Hz} ou None se o Demucs não estiver instalado.
    O resultado fica guardado em cache_root, então cada música só é separada uma vez."""
    global _MODEL
    key = safe_name(os.path.splitext(os.path.basename(path))[0])
    cdir = os.path.join(cache_root, key)
    files = {n: os.path.join(cdir, n + ".npy") for n in STEMS}
    if all(os.path.exists(f) for f in files.values()):
        return {n: np.load(f).astype(np.float64) for n, f in files.items()}
    try:
        import torch
        from demucs.apply import apply_model
        from demucs.pretrained import get_model
    except Exception:
        return None
    from scipy.signal import resample_poly
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "2", "-ar", "44100", "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    st = np.frombuffer(raw, dtype=np.float32).reshape(-1, 2).T.copy()
    dev = "cuda" if torch.cuda.is_available() else "cpu"
    if _MODEL is None:
        _MODEL = get_model("htdemucs_6s")
        _MODEL.eval()
    wav = torch.from_numpy(st)
    ref = wav.mean(0)
    mu, sd = float(ref.mean()), float(ref.std()) + 1e-8
    with torch.no_grad():
        out = apply_model(_MODEL, ((wav - mu) / sd)[None], device=dev, split=True, overlap=0.25, progress=False)[0]
    out = (out * sd + mu).cpu().numpy()
    os.makedirs(cdir, exist_ok=True)
    res = {}
    for i, n in enumerate(_MODEL.sources):
        mono = resample_poly(out[i].mean(axis=0), 1, 2)          # 44,1 kHz -> 22,05 kHz
        np.save(os.path.join(cdir, n + ".npy"), mono.astype(np.float16))
        res[n] = mono.astype(np.float64)
    return res


def pick_lead(stems):
    """Qual trilha vira chart: a guitarra, a não ser que ela quase não toque (ex.: música de piano)."""
    def presence(x):
        r = np.sqrt(uniform_filter1d(x ** 2, SR // 10)[::SR // 20])
        return float(np.mean(r > 0.02)) * float(np.sqrt(np.mean(x ** 2)))
    score = {n: presence(stems[n]) for n in ("guitar", "piano", "other")}
    if score["guitar"] >= 0.35 * max(score.values()):
        return "guitar"
    return max(score, key=score.get)


# ================================================================ escrita

def write_chart(path, meta, tempo_rows, events, tracks, phrases):
    title, artist, album, genre, audio_name = meta
    lines = [
        "[Song]", "{",
        f'  Name = "{title}"', f'  Artist = "{artist}"', f'  Album = "{album}"', f'  Genre = "{genre}"',
        '  Charter = "Riff Rush auto v3"', "  Offset = 0", f"  Resolution = {RES}",
        f'  MusicStream = "{audio_name}"', "}",
        "[SyncTrack]", "{",
    ] + tempo_rows + ["}", "[Events]", "{"]
    lines += [f'  {tick} = E "section {name}"' for tick, name in events]
    lines += ["}"]
    for lvl in LEVELS:
        lines += [f"[{lvl}Single]", "{"]
        rows = []
        for n in tracks[lvl]:
            t = n["tick"]
            if n["open"]:
                rows.append((t, 0, f"N 7 {n['sus']}"))
            else:
                for f in n["chord"]:
                    rows.append((t, 0, f"N {f} {n['sus']}"))
            if n["force"]:
                rows.append((t, 1, "N 5 0"))
            if n["tap"]:
                rows.append((t, 2, "N 6 0"))
        ticks = [n["tick"] for n in tracks[lvl]]
        for start, length in phrases:
            if any(start <= t < start + length for t in ticks):
                rows.append((start, -1, f"S 2 {length}"))
        for t, _, txt in sorted(rows, key=lambda r: (r[0], r[1], r[2])):
            lines.append(f"  {t} = {txt}")
        lines.append("}")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def safe_name(s):
    s = s.replace("/", " & ")
    s = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "", s).strip().rstrip(".")
    return s[:80] or "musica"


def write_audio(src, folder, pad):
    """Copia o áudio; se precisar de silêncio no começo, recodifica com o silêncio na frente."""
    ext = os.path.splitext(src)[1].lower()
    for old in ("song.mp3", "song.ogg"):
        p = os.path.join(folder, old)
        if os.path.exists(p) and os.path.abspath(p) != os.path.abspath(src):
            os.remove(p)
    if pad <= 0 and ext in (".mp3", ".ogg"):
        name = "song" + ext
        if os.path.abspath(src) != os.path.abspath(os.path.join(folder, name)):
            shutil.copyfile(src, os.path.join(folder, name))
        return name
    ms = int(round(pad * 1000))
    filt = ["-af", f"adelay={ms}:all=1"] if ms > 0 else []
    try:
        name = "song.mp3"
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-vn"] + filt +
                       ["-c:a", "libmp3lame", "-q:a", "2", os.path.join(folder, name)], check=True)
    except Exception:
        name = "song.ogg"
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-vn"] + filt +
                       ["-c:a", "libvorbis", "-q:a", "6", os.path.join(folder, name)], check=True)
    return name


def analyze(y):
    """Espectro, envelopes e batidas de um sinal."""
    S = spectrogram(y)
    return S, onset_envelope(S, 200.0, 4000.0, 40), onset_envelope(S, 40.0, 160.0, 12), band_rms(S, 200, 4000)


def lead_inputs(sig):
    """Espectro, ataques e volume da trilha que vira chart."""
    S = spectrogram(sig)
    return S, onset_envelope(S, 80.0, 5000.0, 40), band_rms(S, 80, 5000)


def process(path, out_root, use_stems=True, cache_root=None):
    title, artist, album, genre = probe_tags(path)
    print(f"→ {artist + ' - ' if artist else ''}{title}")
    y = decode(path)
    if len(y) < SR * 5:
        print("   curta demais, ignorada")
        return None
    S, env_m, env_low, rms_m = analyze(y)
    beats, fit = choose_beats(onset_envelope(S))

    # ---- trilhas separadas: a guitarra vira chart, a harmonia (sem bateria e voz) lê os acordes
    stems = separate(path, cache_root) if use_stems and cache_root else None
    lead_name = None
    if stems:
        n = min(len(y), *(len(v) for v in stems.values()))
        stems = {k: v[:n] for k, v in stems.items()}
        lead_name = pick_lead(stems)
        print(f"   trilha do chart: {lead_name} (separada pelo Demucs)")

    def lead_and_root(y_mix, st):
        if not st:
            S_, e_, _, r_ = analyze(y_mix)
            return S_, e_, r_, S_
        S_l, e_l, r_l = lead_inputs(st[lead_name])
        S_h = spectrogram(st["guitar"] + st["bass"] + st["piano"] + st["other"])
        return S_l, e_l, r_l, S_h

    S_lead, env_lead, rms_lead, S_root = lead_and_root(y, stems)

    # ---- silêncio antes da primeira nota: onde a trilha do chart começa a tocar?
    rms_all = np.sqrt((S_lead ** 2).mean(axis=1))
    loud = rms_all / (np.percentile(rms_all, 98) + 1e-9) >= 0.08
    first_t = next((f / FPS + ONSET_SHIFT for f in pick_onsets(env_lead, 0.06, MIN_NOTE_GAP) if loud[f]), LEAD_IN)
    pad = float(np.ceil(max(0.0, LEAD_IN + 0.06 - first_t) * 100) / 100)
    if pad > 0:                                            # o áudio ganha silêncio na frente
        z = np.zeros(int(round(pad * SR)))
        y = np.concatenate([z, y])
        if stems:
            stems = {k: np.concatenate([z, v]) for k, v in stems.items()}
        S, env_m, env_low, rms_m = analyze(y)
        S_lead, env_lead, rms_lead, S_root = lead_and_root(y, stems)
        beats = beats + pad
    per0 = beats[1] - beats[0]
    while beats[0] - per0 > 0.05:                          # batidas até o começo do áudio
        beats = np.insert(beats, 0, beats[0] - per0)

    # ---- compasso: alinha a contagem para o "1" cair no começo do compasso
    chroma, timbre, energy, lowe = beat_features(S, beats)
    phase = find_downbeat(chroma, lowe, env_low, beats)
    shift = 4 - phase if phase else 4                      # batida k fica no tick (k + shift) * RES
    nb = len(beats) - 1

    def tick_time(tick):
        b = tick / RES - shift
        if b < 0:
            return beats[0] * tick / (shift * RES)
        return beat_to_time(b, beats)

    def time_to_tick(t):
        if t < beats[0]:
            return t / beats[0] * shift * RES
        return (to_beat(t, beats) + shift) * RES

    bar_beats = list(range(phase - 4 if phase else 0, nb, 4))
    bar_beats = [b for b in bar_beats if b + shift >= 0]
    bar_ticks = np.array([(b + shift) * RES for b in bar_beats], dtype=int)

    # ---- estrutura
    on_b = np.array([to_beat(f / FPS + ONSET_SHIFT, beats) for f in pick_onsets(env_lead, 0.06, MIN_NOTE_GAP)])
    dens = np.array([((on_b >= b) & (on_b < b + 4)).sum() for b in bar_beats], dtype=float)
    sec = find_sections(chroma, timbre, energy, bar_beats, nb, dens)
    sections = [(int(bar_ticks[a]), lab) for a, lab in sec]
    if sections:
        sections[0] = (0, sections[0][1])
    total = {}
    for _, lab in sections:
        total[lab] = total.get(lab, 0) + 1
    events, seen = [], {}
    for tick, lab in sections:
        if total[lab] > 1 and lab not in ("Intro", "Outro"):
            seen[lab] = seen.get(lab, 0) + 1
            events.append((tick, f"{lab} {seen[lab]}"))
        else:
            events.append((tick, lab))

    def section_at(tick):
        lab = sections[0][1] if sections else "Verse"
        for t, l in sections:
            if t <= tick:
                lab = l
        return lab

    # ---- notas
    expert = build_expert(S_lead, env_lead, env_low, rms_lead, beats, shift, bar_ticks, section_at, S_root)
    expert = [n for n in expert if tick_time(n["tick"]) >= LEAD_IN]
    if len(expert) < 10:
        print("   poucas notas, ignorada")
        return None
    med = float(np.median([n["strength"] for n in expert]))
    tracks = {lvl: finish_track(cap_density(thin(expert, lvl), lvl, tick_time), lvl, tick_time, time_to_tick, med)
              for lvl in LEVELS}
    phrases = star_phrases(tracks["Expert"], bar_ticks, sections)

    # ---- mapa de tempo (o trecho antes da 1ª batida dura `shift` batidas)
    rows = ["  0 = TS 4", f"  0 = B {int(round(60.0 * shift / beats[0] * 1000))}"]
    for k in range(nb):
        rows.append(f"  {(k + shift) * RES} = B {int(round(60.0 / (beats[k + 1] - beats[k]) * 1000))}")

    folder = os.path.join(out_root, safe_name(f"{artist} - {title}" if artist else title))
    os.makedirs(folder, exist_ok=True)
    audio_name = write_audio(path, folder, pad)
    subprocess.run(["ffmpeg", "-v", "quiet", "-y", "-i", path, "-an", "-frames:v", "1", "-vf",
                    "scale=256:256:force_original_aspect_ratio=increase,crop=256:256",
                    os.path.join(folder, "album.jpg")])
    write_chart(os.path.join(folder, "notes.chart"), (title, artist, album, genre, audio_name),
                rows, events, tracks, phrases)
    length_ms = int(len(y) / SR * 1000)
    with open(os.path.join(folder, "song.ini"), "w", encoding="utf-8") as f:
        f.write(f"[song]\nname = {title}\nartist = {artist}\nalbum = {album}\ngenre = {genre}\n"
                f"charter = Riff Rush auto v3\nsong_length = {length_ms}\ndelay = 0\n"
                f"hopo_frequency = {HOPO_TICKS}\n"
                f"preview_start_time = {int(length_ms * 0.35)}\n")

    ex = tracks["Expert"]
    bpm = 60 / np.median(np.diff(beats))
    print(f"   {bpm:.0f} BPM (encaixe {fit:.0%}) | 1ª nota em {tick_time(ex[0]['tick']) * 1000:.0f} ms"
          + (f" (+{pad:.2f}s de silêncio no áudio)" if pad else ""))
    print("   partes: " + ", ".join(n for _, n in events))
    print(f"   Expert {len(ex)} | Difícil {len(tracks['Hard'])} | Médio {len(tracks['Medium'])} | "
          f"Fácil {len(tracks['Easy'])} | acordes {sum(len(n['chord']) > 1 for n in ex)} | "
          f"HOPO {sum(n['hopo'] and not n['force'] for n in ex)} | strum forçado {sum(n['force'] for n in ex)} | "
          f"tap {sum(n['tap'] for n in ex)} | abertas {sum(n['open'] for n in ex)} | "
          f"sustains {sum(n['sus'] > 0 for n in ex)} | Star Power {len(phrases)}")
    return folder


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description="Cria charts automáticos para o Riff Rush")
    ap.add_argument("entradas", nargs="+", help="arquivos de áudio ou pastas")
    ap.add_argument("--saida", default=os.path.join(here, "..", "songs"), help="pasta songs/ do jogo")
    ap.add_argument("--cache", default=os.path.join(here, "..", "..", "separador", "cache"),
                    help="onde guardar as trilhas separadas pelo Demucs")
    ap.add_argument("--sem-separar", action="store_true", help="não usa o Demucs (só a mistura)")
    args = ap.parse_args()
    files = []
    for e in args.entradas:
        if os.path.isdir(e):
            for root, _, names in os.walk(e):
                low = [n.lower() for n in names]
                if "notes.mid" in low or "notes.chart" in low:
                    continue                               # já tem chart (ex.: GH3): use importar_mid.py
                files += [os.path.join(root, n) for n in sorted(names) if n.lower().endswith(AUDIO_EXTS)]
        elif e.lower().endswith(AUDIO_EXTS):
            files.append(e)
    if not files:
        sys.exit("Nenhum arquivo de áudio encontrado.")
    ok = 0
    for f in files:
        try:
            if process(f, args.saida, not args.sem_separar, os.path.abspath(args.cache)):
                ok += 1
        except Exception as ex:
            import traceback
            traceback.print_exc()
            print(f"   ERRO: {ex}")
        sys.stdout.flush()
    print(f"\n{ok}/{len(files)} músicas prontas em {os.path.abspath(args.saida)}")


if __name__ == "__main__":
    main()
