"""Gera a música de demonstração original "Neon Riff" (áudio + chart no formato Clone Hero).

Uso:  python gerar_demo.py  (precisa de numpy, scipy e ffmpeg no PATH)
Saída: ../songs/demo/song.ogg, notes.chart e song.ini
"""
import os
import subprocess
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, lfilter

SR = 44100
BPM = 120
RES = 192                 # ticks por semínima
EIGHTH = 60 / BPM / 2     # segundos por colcheia
EIGHTH_TICKS = RES // 2
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "songs", "demo")

# ---------- Composição (pos e duração em colcheias, grau da escala 0..4, acorde opcional) ----------
A = [(0, 2, 0), (2, 1, 1), (3, 1, 2), (4, 2, 3), (6, 2, 2)]
B = [(0, 1, 4), (1, 1, 3), (2, 1, 2), (3, 1, 1), (4, 4, 0)]
C = [(0, 1, 0), (1, 1, 1), (2, 1, 2), (3, 1, 1), (4, 1, 2), (5, 1, 3), (6, 2, 4)]
D = [(0, 3, 2), (3, 1, 1), (4, 4, 0)]
F1 = [(0, 2, 4, 2), (2, 1, 3), (3, 1, 2), (4, 2, 3, 1), (6, 2, 4)]
F2 = [(0, 2, 3, 1), (2, 2, 2), (4, 4, 0, 2)]
F3 = [(0, 1, 1), (1, 1, 2), (2, 1, 3), (3, 1, 4), (4, 2, 3, 0), (6, 2, 2)]
F4 = [(0, 6, 4, 2), (6, 1, 3), (7, 1, 2)]
R1 = [(0, .5, 0), (.5, .5, 1), (1, .5, 2), (1.5, .5, 3), (2, .5, 4), (2.5, .5, 3), (3, .5, 2),
      (3.5, .5, 1), (4, 2, 0), (6, 1, 2), (7, 1, 4)]
R2 = [(0, .5, 4), (.5, .5, 3), (1, .5, 2), (1.5, .5, 1), (2, .5, 0), (2.5, .5, 1), (3, .5, 2),
      (3.5, .5, 3), (4, 4, 4, 2)]
END1 = [(0, 8, 0)]
END2 = [(0, 6, 0, 2)]

bars = [None, None]                               # intro só bateria
bars += [A, B, A, D, C, B, C, D]                  # verso
bars += [F1, F2, F3, F4, F1, F2, F3, D]           # refrão
bars += [R1, R2, R1, R2]                          # ponte
bars += [F1, F2, F3, F4, F1, F2, F3, D]           # refrão
bars += [END1, END2, None]                        # final
N_BARS = len(bars)

PROG = [110.0, 87.31, 130.81, 98.0]               # Am F C G (fundamentais)
CHORDS = [[220.0, 261.63, 329.63], [174.61, 220.0, 261.63], [261.63, 329.63, 392.0], [196.0, 246.94, 293.66]]
PENTA = [0, 3, 5, 7, 10]


def freq(deg):
    return 440.0 * 2 ** (PENTA[deg] / 12)


# ---------- Síntese ----------
total = int((N_BARS * 8 * EIGHTH + 1.5) * SR)
mix = np.zeros(total)


def add(sig, start_s, gain=1.0):
    i = int(start_s * SR)
    j = min(total, i + len(sig))
    if i < total:
        mix[i:j] += sig[: j - i] * gain


def env(n, a=0.005, r=0.08):
    e = np.ones(n)
    na, nr = int(a * SR), int(r * SR)
    if na:
        e[:na] = np.linspace(0, 1, na)
    if nr and nr < n:
        e[-nr:] *= np.linspace(1, 0, nr)
    return e


def lowpass(x, cutoff):
    b, a = butter(2, cutoff / (SR / 2))
    return lfilter(b, a, x)


def kick():
    t = np.arange(int(0.35 * SR)) / SR
    f = 50 + 110 * np.exp(-t * 30)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 9)


def snare():
    t = np.arange(int(0.25 * SR)) / SR
    noise = lowpass(np.random.randn(len(t)), 6000) * np.exp(-t * 18)
    return 0.7 * noise + 0.4 * np.sin(2 * np.pi * 190 * t) * np.exp(-t * 25)


def hat():
    t = np.arange(int(0.06 * SR)) / SR
    n = np.random.randn(len(t))
    n = n - lowpass(n, 7000)
    return n * np.exp(-t * 70)


def saw(f, dur):
    t = np.arange(int(dur * SR)) / SR
    return 2 * ((t * f) % 1.0) - 1


def lead(f, dur):
    s = saw(f, dur) + 0.6 * saw(f * 1.006, dur) + 0.3 * saw(f * 2, dur)
    s = lowpass(s, 3500)
    return s * env(len(s), 0.01, min(0.15, dur * 0.4))


def bass(f, dur):
    t = np.arange(int(dur * SR)) / SR
    s = np.sign(np.sin(2 * np.pi * f * t)) * 0.6 + np.sin(2 * np.pi * f * t)
    return lowpass(s, 700) * env(len(s), 0.005, 0.05)


def pad(fs, dur):
    t = np.arange(int(dur * SR)) / SR
    s = sum(np.sin(2 * np.pi * f * t) + 0.3 * np.sin(4 * np.pi * f * t) for f in fs)
    return s * env(len(s), 0.3, 0.5)


np.random.seed(7)
K, S, H = kick(), snare(), hat()
for bar in range(N_BARS - 1):
    t0 = bar * 8 * EIGHTH
    root = PROG[bar % 4]
    for e in range(8):
        te = t0 + e * EIGHTH
        add(H, te, 0.25 if e % 2 else 0.35)
        if e in (0, 4) or (e == 7 and bar % 2):
            add(K, te, 0.9)
        if e in (2, 6):
            add(S, te, 0.55)
        if bar >= 2:
            add(bass(root, EIGHTH * 0.9), te, 0.35)
    add(pad(CHORDS[bar % 4], 8 * EIGHTH), t0, 0.06)
    notes = bars[bar]
    if notes:
        for n in notes:
            pos, ln, deg = n[0], n[1], n[2]
            dur = ln * EIGHTH * 0.95
            add(lead(freq(deg), dur), t0 + pos * EIGHTH, 0.22)
            if len(n) > 3:
                add(lead(freq(n[3]), dur), t0 + pos * EIGHTH, 0.15)

mix /= np.max(np.abs(mix)) * 1.12
os.makedirs(OUT, exist_ok=True)
wav_path = os.path.join(OUT, "_tmp.wav")
wavfile.write(wav_path, SR, (mix * 32767).astype(np.int16))
subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav_path, "-c:a", "libvorbis", "-q:a", "5",
                os.path.join(OUT, "song.ogg")], check=True)
os.remove(wav_path)

# ---------- Chart ----------
def chart_notes(level):
    out = []
    for bar, notes in enumerate(bars):
        if not notes:
            continue
        for n in notes:
            pos, ln, deg = n[0], n[1], n[2]
            if level == "Hard" and pos % 1:
                continue
            if level == "Medium" and pos % 2:
                continue
            if level == "Easy" and pos % 4:
                continue
            lane = deg
            if level == "Medium":
                lane = min(deg, 3)
            elif level == "Easy":
                lane = round(deg * 2 / 4)
            tick = int(bar * 8 * EIGHTH_TICKS + pos * EIGHTH_TICKS)
            sus = int(ln * EIGHTH_TICKS - EIGHTH_TICKS / 2) if ln >= 3 else 0
            out.append((tick, lane, sus))
            if level == "Expert" and len(n) > 3:
                out.append((tick, n[3], sus))
    lines = sorted(set(out))
    return "\n".join(f"  {t} = N {l} {s}" for t, l, s in lines)


chart = ['[Song]', '{', '  Name = "Neon Riff (Demo)"', '  Artist = "Riff Rush"', '  Charter = "gerar_demo.py"',
         '  Offset = 0', f'  Resolution = {RES}', '  MusicStream = "song.ogg"', '}',
         '[SyncTrack]', '{', '  0 = TS 4', f'  0 = B {BPM * 1000}', '}', '[Events]', '{', '}']
for lvl in ["Expert", "Hard", "Medium", "Easy"]:
    chart += [f"[{lvl}Single]", "{", chart_notes(lvl), "}"]
with open(os.path.join(OUT, "notes.chart"), "w", encoding="utf-8") as f:
    f.write("\n".join(chart) + "\n")
with open(os.path.join(OUT, "song.ini"), "w", encoding="utf-8") as f:
    f.write("[song]\nname = Neon Riff (Demo)\nartist = Riff Rush\ncharter = gerar_demo.py\ndelay = 0\n")
print("ok:", N_BARS, "compassos")
