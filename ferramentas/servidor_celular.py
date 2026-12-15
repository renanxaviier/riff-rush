"""Servidor do Riff Rush para o celular (Wi-Fi de casa ou Tailscale).

  - http://IP:8000/              página para baixar e instalar o APK
  - http://IP:8000/RiffRush.apk e /RiffRush_Lite.apk  os APKs (com retomada se a conexão cair)
  - http://IP:8000/musicas.json  lista das músicas do PC (o jogo usa para sincronizar)
  - http://IP:8000/musicas/<pasta>/<arquivo>
  - UDP 8912: responde "RIFFRUSH_SONGS <porta>" para o jogo achar o PC sozinho no Wi-Fi

Uso: python servidor_celular.py [--porta 8000]
"""
import argparse
import html
import json
import os
import socket
import subprocess
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
SONGS = os.path.abspath(os.path.join(HERE, "..", "songs"))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
APKS = [  # (arquivo, título, descrição)
    ("RiffRush.apk", "Riff Rush (completo)", "já vem com todas as músicas dentro"),
    ("RiffRush_Lite.apk", "Riff Rush Lite", "leve; as músicas vêm do PC pelo botão Baixar músicas"),
]
SONG_EXTS = (".chart", ".ini", ".mp3", ".ogg", ".wav", ".opus", ".png", ".jpg", ".jpeg")
DISCOVERY_PORT = 8912
MIME = {".apk": "application/vnd.android.package-archive", ".json": "application/json",
        ".mp3": "audio/mpeg", ".ogg": "audio/ogg", ".png": "image/png", ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg", ".chart": "text/plain; charset=utf-8", ".ini": "text/plain; charset=utf-8"}


def song_index():
    out = []
    if not os.path.isdir(SONGS):
        return out
    for d in sorted(os.listdir(SONGS)):
        full = os.path.join(SONGS, d)
        if not os.path.isdir(full):
            continue
        files = []
        for f in sorted(os.listdir(full)):
            low = f.lower()
            if low.endswith(SONG_EXTS) and not low.startswith(("preview", "crowd")):
                st = os.stat(os.path.join(full, f))
                files.append({"name": f, "size": st.st_size, "mtime": int(st.st_mtime)})
        if any(x["name"].lower().endswith(".chart") for x in files):
            name, artist = song_meta(full, d)
            out.append({"dir": d, "name": name, "artist": artist,
                        "size": sum(x["size"] for x in files), "files": files})
    return out


def song_meta(folder, fallback):
    """Nome e artista da música (song.ini ou cabeçalho do notes.chart)."""
    name, artist = "", ""
    ini = os.path.join(folder, "song.ini")
    if os.path.isfile(ini):
        with open(ini, encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                k, _, v = line.partition("=")
                k = k.strip().lower()
                if k == "name" and not name:
                    name = v.strip()
                elif k == "artist" and not artist:
                    artist = v.strip()
    chart = os.path.join(folder, "notes.chart")
    if (not name or not artist) and os.path.isfile(chart):
        with open(chart, encoding="utf-8", errors="ignore") as fh:
            for i, line in enumerate(fh):
                if i > 40:
                    break
                k, _, v = line.partition("=")
                k = k.strip().lower()
                v = v.strip().strip('"')
                if k == "name" and not name:
                    name = v
                elif k == "artist" and not artist:
                    artist = v
    return (name or fallback), artist


def local_ips():
    ips = set()
    try:
        for ip in socket.gethostbyname_ex(socket.gethostname())[2]:
            if not ip.startswith("127."):
                ips.add(ip)
    except OSError:
        pass
    try:  # o IP usado para sair para a rede
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))
        ips.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    ts = set()
    try:
        r = subprocess.run(["tailscale", "ip", "-4"], capture_output=True, text=True, timeout=5)
        ts = {x.strip() for x in r.stdout.split() if x.strip()}
    except Exception:
        pass
    return sorted(ips - ts), sorted(ts)


class Handler(BaseHTTPRequestHandler):
    server_version = "RiffRush/1.0"

    def log_message(self, fmt, *args):
        sys.stdout.write("  %s %s\n" % (self.address_string(), fmt % args))
        sys.stdout.flush()

    def _send_file(self, path):
        size = os.path.getsize(path)
        start, end = 0, size - 1
        rng = self.headers.get("Range")
        if rng and rng.startswith("bytes="):
            a, _, b = rng[6:].partition("-")
            start = int(a) if a else 0
            end = int(b) if b else size - 1
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        else:
            self.send_response(200)
        ext = os.path.splitext(path)[1].lower()
        self.send_header("Content-Type", MIME.get(ext, "application/octet-stream"))
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        if ext == ".apk":
            self.send_header("Content-Disposition", 'attachment; filename="RiffRush.apk"')
        self.end_headers()
        with open(path, "rb") as f:
            f.seek(start)
            left = end - start + 1
            while left > 0:
                chunk = f.read(min(1 << 20, left))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (ConnectionError, OSError):
                    return
                left -= len(chunk)

    def _send_bytes(self, data, ctype):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = urllib.parse.unquote(urllib.parse.urlparse(self.path).path)
        if path in ("/", "/index.html"):
            n = len(song_index())
            btns = ""
            for fname, title, desc in APKS:
                full = os.path.join(ROOT, fname)
                if os.path.exists(full):
                    mb = os.path.getsize(full) / 1e6
                    btns += (f'<a style="display:block;background:#B8402B;color:#fff;padding:16px;border-radius:10px;'
                             f'text-align:center;font-size:21px;text-decoration:none;margin:12px 0 4px" href="/{fname}">'
                             f'{html.escape(title)} ({mb:.0f} MB)</a><div style="color:#A89F8E;text-align:center">'
                             f'{html.escape(desc)}</div>')
            if not btns:
                btns = "<p>Nenhum APK exportado ainda.</p>"
            body = f"""<!doctype html><html lang="pt-BR"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Riff Rush</title>
<body style="background:#141110;color:#EDE3CF;font-family:sans-serif;padding:24px;max-width:520px;margin:auto">
<h1 style="font-size:40px;margin:0">RIFF <span style="color:#D9482F">RUSH</span></h1>
{btns}
<p>As duas versões podem ficar instaladas juntas. Depois de baixar, toque no arquivo para instalar
(o Android pode pedir para permitir instalar apps desta fonte).</p>
<p>Músicas disponíveis neste PC: <b>{n}</b>. No jogo: <b>Ajustes → Baixar músicas do PC</b>.</p>
</body></html>"""
            self._send_bytes(body.encode("utf-8"), "text/html; charset=utf-8")
        elif path.lstrip("/") in [a[0] for a in APKS] and os.path.exists(os.path.join(ROOT, path.lstrip("/"))):
            self._send_file(os.path.join(ROOT, path.lstrip("/")))
        elif path == "/musicas.json":
            data = json.dumps({"songs": song_index()}, ensure_ascii=False).encode("utf-8")
            self._send_bytes(data, "application/json; charset=utf-8")
        elif path.startswith("/musicas/"):
            rel = path[len("/musicas/"):]
            full = os.path.abspath(os.path.join(SONGS, *rel.split("/")))
            if full.startswith(SONGS + os.sep) and os.path.isfile(full) and full.lower().endswith(SONG_EXTS):
                self._send_file(full)
            else:
                self.send_error(404)
        else:
            self.send_error(404)

    def do_HEAD(self):
        self.send_response(200)
        self.end_headers()


def discovery(port):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("", DISCOVERY_PORT))
    except OSError:
        return
    while True:
        try:
            data, addr = s.recvfrom(256)
            if data.startswith(b"RIFFRUSH_SONGS?"):
                s.sendto(f"RIFFRUSH_SONGS {port}".encode(), addr)
        except OSError:
            pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--porta", type=int, default=8000)
    args = ap.parse_args()
    lan, ts = local_ips()
    print("=" * 60)
    print(" RIFF RUSH - servidor para o celular")
    print("=" * 60)
    apks = [t for f, t, _ in APKS if os.path.exists(os.path.join(ROOT, f))]
    print(f" Músicas: {len(song_index())}   APKs: {', '.join(apks) if apks else 'nenhum exportado'}")
    print("\n No celular, abra no navegador:")
    for ip in lan:
        print(f"   Wi-Fi de casa:  http://{ip}:{args.porta}")
    for ip in ts:
        print(f"   Tailscale:      http://{ip}:{args.porta}")
    print("\n No jogo (Ajustes -> Baixar músicas do PC) o endereço é o mesmo, sem o http://")
    print(" Deixe esta janela aberta enquanto o celular baixa. Para parar, feche a janela.\n")
    sys.stdout.flush()
    threading.Thread(target=discovery, args=(args.porta,), daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", args.porta), Handler).serve_forever()


if __name__ == "__main__":
    main()
