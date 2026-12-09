"""Importa músicas no formato Clone Hero com notes.mid (ex.: rips do Guitar Hero III) para o Riff Rush.

Para cada pasta com notes.mid:
  - copia o áudio (song/guitar/rhythm/bass...), a capa e o song.ini para RiffRush/songs/<pasta>;
  - converte notes.mid -> notes.chart (formato que o jogo lê), mantendo tudo da faixa PART GUITAR:
    notas e sustains das 4 dificuldades, HOPO/strum forçados, Star Power, solos ignorados,
    marcadores de seção do EVENTS e o mapa de tempo/compasso.

Uso:
    python importar_mid.py PASTA_ORIGEM [--saida ../songs] [--com-coop]
"""
import argparse
import os
import shutil
import struct
import sys

BASES = {"Expert": 96, "Hard": 84, "Medium": 72, "Easy": 60}
SP_NOTE = 116
TAP_NOTE = 104
PS_DIFF = {"Easy": 0, "Medium": 1, "Hard": 2, "Expert": 3}
AUDIO = (".mp3", ".ogg", ".wav", ".opus")
SKIP_AUDIO = ("preview", "crowd")
COPY_OTHER = ("song.ini", "album.png", "album.jpg", "background.png", "background.jpg")


# ------------------------------------------------------------------ leitura do MIDI

def _vlq(data, j):
    v = 0
    while True:
        c = data[j]
        j += 1
        v = (v << 7) | (c & 0x7F)
        if c < 0x80:
            return v, j


def read_midi(path):
    b = open(path, "rb").read()
    if b[:4] != b"MThd":
        raise ValueError("não é um arquivo MIDI")
    _, ntr, div = struct.unpack(">HHH", b[8:14])
    if div & 0x8000:
        raise ValueError("MIDI com tempo SMPTE não suportado")
    i = 8 + struct.unpack(">I", b[4:8])[0]
    tracks = []
    for _ in range(ntr):
        if b[i:i + 4] != b"MTrk":
            break
        length = struct.unpack(">I", b[i + 4:i + 8])[0]
        data = b[i + 8:i + 8 + length]
        i += 8 + length
        ev, j, tick, run = [], 0, 0, None
        name = ""
        while j < len(data):
            dt, j = _vlq(data, j)
            tick += dt
            st = data[j]
            if st == 0xFF:
                ty = data[j + 1]
                ln, j = _vlq(data, j + 2)
                payload = data[j:j + ln]
                j += ln
                if ty == 0x03 and not name:
                    name = payload.decode("latin1")
                ev.append((tick, "meta", ty, payload))
            elif st in (0xF0, 0xF7):
                ln, j = _vlq(data, j + 1)
                ev.append((tick, "sysex", 0, data[j:j + ln]))
                j += ln
            else:
                if st & 0x80:
                    run = st
                    j += 1
                kind = run >> 4
                if kind in (0x8, 0x9):
                    note, vel = data[j], data[j + 1]
                    j += 2
                    on = kind == 0x9 and vel > 0
                    ev.append((tick, "on" if on else "off", note, vel))
                elif kind in (0xA, 0xB, 0xE):
                    j += 2
                else:
                    j += 1
        tracks.append((name, ev))
    return div, tracks


def note_spans(events):
    """{nota: [(início, fim)]} pareando note on/off."""
    open_, spans = {}, {}
    for tick, kind, note, _ in events:
        if kind == "on":
            open_.setdefault(note, []).append(tick)
        elif kind == "off" and open_.get(note):
            start = open_[note].pop(0)
            spans.setdefault(note, []).append((start, tick))
    return spans


# ------------------------------------------------------------------ conversão

def convert(mid_path, chart_path, title="", artist=""):
    res, tracks = read_midi(mid_path)
    tempo_rows = []
    sections = []
    guitar = None
    for name, ev in tracks:
        up = name.upper()
        if up == "EVENTS":
            for tick, kind, ty, payload in ev:
                if kind == "meta" and ty in (1, 6):
                    txt = payload.decode("latin1").strip()
                    if txt.startswith("[section") or txt.startswith("[prc_"):
                        nm = txt.strip("[]").replace("section ", "").replace("prc_", "").replace("_", " ")
                        sections.append((tick, nm.strip()))
        elif up == "PART GUITAR":
            guitar = ev
        for tick, kind, ty, payload in ev:
            if kind != "meta":
                continue
            if ty == 0x51 and len(payload) == 3:
                mpqn = int.from_bytes(payload, "big")
                tempo_rows.append((tick, 0, f"B {round(60_000_000_000 / mpqn)}"))
            elif ty == 0x58 and len(payload) >= 2:
                num, den_pow = payload[0], payload[1]
                tempo_rows.append((tick, -1, f"TS {num}" + (f" {den_pow}" if den_pow != 2 else "")))
    if guitar is None:
        raise ValueError("sem a faixa PART GUITAR")
    if not any(r[2].startswith("B ") and r[0] == 0 for r in tempo_rows):
        tempo_rows.append((0, 0, "B 120000"))
    if not any(r[2].startswith("TS") and r[0] == 0 for r in tempo_rows):
        tempo_rows.append((0, -1, "TS 4"))

    spans = note_spans(guitar)
    # tap: nota 104 (todas as dificuldades) ou SysEx do Phase Shift (por dificuldade)
    ps_tap = {k: [] for k in PS_DIFF}
    open_tap = {}
    for tick, kind, _, payload in guitar:
        if kind == "sysex" and len(payload) >= 7 and payload[:4] == b"PS\x00\x00" and payload[5] == 4:
            diff, on = payload[4], payload[6]
            for lvl, code in PS_DIFF.items():
                if diff in (code, 0xFF):
                    if on:
                        open_tap[lvl] = tick
                    elif lvl in open_tap:
                        ps_tap[lvl].append((open_tap.pop(lvl), tick))
    ch_thr = 170 * res / 480.0          # limiar de HOPO do Clone Hero para .mid
    our_thr = res / 3.0                 # limiar que o jogo usa ao ler o .chart
    sp = sorted(spans.get(SP_NOTE, []))
    lines = ["[Song]", "{", f'  Name = "{title}"', f'  Artist = "{artist}"',
             '  Charter = "importado de notes.mid"', "  Offset = 0", f"  Resolution = {res}", "}",
             "[SyncTrack]", "{"]
    lines += [f"  {t} = {txt}" for t, _, txt in sorted(tempo_rows)]
    lines += ["}", "[Events]", "{"]
    lines += [f'  {t} = E "section {n}"' for t, n in sorted(sections)]
    lines += ["}"]
    stats = {}
    for lvl, base in BASES.items():
        groups = {}
        for fret in range(5):
            for a, z in spans.get(base + fret, []):
                length = z - a
                if length <= res // 4:       # nota curta = sem sustain
                    length = 0
                g = groups.setdefault(a, {})
                g[fret] = max(g.get(fret, 0), length)
        if not groups:
            continue
        force_h = spans.get(base + 5, [])
        force_s = spans.get(base + 6, [])
        taps = spans.get(TAP_NOTE, []) + ps_tap[lvl]
        inside = lambda t, rng: any(a <= t < max(z, a + 1) for a, z in rng)
        rows = []
        prev_t, prev_f = None, []
        n_hopo = 0
        for t in sorted(groups):
            g = groups[t]
            frets = sorted(g)
            for f in frets:
                rows.append((t, 0, f"N {f} {g[f]}"))
            if len(frets) == 1 and prev_t is not None:
                gap = t - prev_t
                natural_ch = gap <= ch_thr and frets[0] not in prev_f
                want = natural_ch
                if inside(t, force_h):
                    want = True
                if inside(t, force_s):
                    want = False
                ours = gap <= our_thr and frets[0] not in prev_f
                if want != ours:
                    rows.append((t, 1, "N 5 0"))   # inverte a leitura natural do jogo
                n_hopo += want
            if len(frets) == 1 and taps and inside(t, taps):
                rows.append((t, 2, "N 6 0"))
            prev_t, prev_f = t, frets
        for a, z in sp:
            rows.append((a, -1, f"S 2 {max(1, z - a)}"))
        lines += [f"[{lvl}Single]", "{"]
        lines += [f"  {t} = {txt}" for t, _, txt in sorted(rows, key=lambda r: (r[0], r[1], r[2]))]
        lines += ["}"]
        stats[lvl] = (len(groups), n_hopo)
    with open(chart_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    return stats, len(sections), len(sp)


def read_ini(path):
    out = {}
    try:
        for line in open(path, encoding="utf-8-sig", errors="replace"):
            if "=" in line:
                k, v = line.split("=", 1)
                out[k.strip().lower()] = v.strip()
    except OSError:
        pass
    return out


def mix_backing(stems, out_path):
    """Junta as trilhas que não são guitarra numa só (o celular toca 2 arquivos em vez de 9)."""
    cmd = ["ffmpeg", "-v", "error", "-y"]
    for p in stems:
        cmd += ["-i", p]
    cmd += ["-filter_complex", f"amix=inputs={len(stems)}:normalize=0:duration=longest:dropout_transition=0,"
            "alimiter=limit=0.72:level=false:attack=5:release=80",
            "-c:a", "libvorbis", "-q:a", "5", out_path]
    import subprocess
    subprocess.run(cmd, check=True)


def import_folder(src, dst_root):
    name = os.path.basename(src.rstrip("\\/"))
    dst = os.path.join(dst_root, name)
    os.makedirs(dst, exist_ok=True)
    # tira o chart/áudio antigo (ex.: a versão gerada automaticamente da mesma música)
    for old in os.listdir(dst):
        low = old.lower()
        if low.endswith(AUDIO) or low in ("notes.chart", "notes.mid"):
            os.remove(os.path.join(dst, old))
    audio = [f for f in os.listdir(src) if f.lower().endswith(AUDIO) and not f.lower().startswith(SKIP_AUDIO)]
    backing = [f for f in audio if not f.lower().startswith("guitar")]
    mixed = False
    if len(backing) >= 3 and shutil.which("ffmpeg"):
        mix_backing([os.path.join(src, f) for f in sorted(backing)], os.path.join(dst, "song.ogg"))
        mixed = True
    for f in os.listdir(src):
        low = f.lower()
        if mixed and low in [b.lower() for b in backing]:
            continue
        if (low.endswith(AUDIO) and not low.startswith(SKIP_AUDIO)) or low in COPY_OTHER:
            target = f
            if low.endswith((".png", ".jpg")):
                # alguns rips têm JPEG com nome .png (o Godot recusa): salva com a extensão certa
                with open(os.path.join(src, f), "rb") as fh:
                    head = fh.read(4)
                real = ".jpg" if head[:2] == b"\xff\xd8" else ".png" if head == b"\x89PNG" else None
                if real:
                    target = os.path.splitext(f)[0] + real
                    for ext in (".png", ".jpg"):
                        stale = os.path.join(dst, os.path.splitext(f)[0] + ext)
                        if ext != real and os.path.exists(stale):
                            os.remove(stale)
                            if os.path.exists(stale + ".import"):
                                os.remove(stale + ".import")
            shutil.copyfile(os.path.join(src, f), os.path.join(dst, target))
    ini = read_ini(os.path.join(src, "song.ini"))
    stats, nsec, nsp = convert(os.path.join(src, "notes.mid"), os.path.join(dst, "notes.chart"),
                               ini.get("name", ""), ini.get("artist", ""))
    ex = stats.get("Expert", (0, 0))
    print(f"✓ {name}: Expert {ex[0]} notas ({ex[1]} HOPO) | {len(stats)} dificuldades | "
          f"{nsec} seções | {nsp} frases de Star Power" + (f" | {len(backing)} trilhas juntadas" if mixed else ""))


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description="Importa músicas com notes.mid para o Riff Rush")
    ap.add_argument("origem", help="pasta com as músicas (procura notes.mid em subpastas)")
    ap.add_argument("--saida", default=os.path.join(here, "..", "songs"))
    ap.add_argument("--com-coop", action="store_true", help="inclui as versões (Co-op)")
    args = ap.parse_args()
    ok = fail = 0
    for root, _, files in os.walk(args.origem):
        if "notes.mid" not in files:
            continue
        if "(co-op)" in os.path.basename(root).lower() and not args.com_coop:
            continue
        try:
            import_folder(root, args.saida)
            ok += 1
        except Exception as ex:
            fail += 1
            print(f"✗ {os.path.basename(root)}: {ex}")
        sys.stdout.flush()
    print(f"\n{ok} músicas importadas, {fail} com erro.")


if __name__ == "__main__":
    main()
