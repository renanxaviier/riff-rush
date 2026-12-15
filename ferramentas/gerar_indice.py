"""
Riff Rush: gera o índice musicas.json de uma pasta com as SUAS músicas,
para hospedar em qualquer site estático com https (o jogo lê e baixa o que você escolher).

O Riff Rush não fornece músicas. Você é responsável pelo conteúdo que hospeda e compartilha.

Uso:
    python gerar_indice.py "C:\\caminho\\da\\pasta\\songs"

A pasta deve ter uma subpasta por música (notes.chart + áudio + song.ini).
O musicas.json é criado dentro dela. Suba a pasta inteira (com o musicas.json) para o seu
site e, no jogo, coloque o endereço da pasta: https://seusite.com/caminho/da/pasta

Formato (aberto):
{
  "songs": [
    {"dir": "Banda - Musica", "name": "Musica", "artist": "Banda", "size": 1234,
     "files": [{"name": "notes.chart", "size": 100, "url": "Banda%20-%20Musica/notes.chart"}, ...]}
  ]
}
"url" pode ser relativa ao musicas.json ou absoluta (https://...).
"""
import json
import os
import sys
import urllib.parse

from servidor_celular import SONG_EXTS, song_meta


def build(root):
    songs = []
    for d in sorted(os.listdir(root)):
        full = os.path.join(root, d)
        if not os.path.isdir(full):
            continue
        files = []
        for f in sorted(os.listdir(full)):
            low = f.lower()
            if low.endswith(SONG_EXTS) and not low.startswith(("preview", "crowd")):
                size = os.path.getsize(os.path.join(full, f))
                url = urllib.parse.quote(d) + "/" + urllib.parse.quote(f)
                files.append({"name": f, "size": size, "url": url})
        if any(x["name"].lower().endswith(".chart") for x in files):
            name, artist = song_meta(full, d)
            songs.append({"dir": d, "name": name, "artist": artist,
                          "size": sum(x["size"] for x in files), "files": files})
    return {"songs": songs}


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    root = os.path.abspath(sys.argv[1])
    if not os.path.isdir(root):
        print("Pasta não encontrada:", root)
        sys.exit(1)
    data = build(root)
    out = os.path.join(root, "musicas.json")
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=1)
    print(f"{len(data['songs'])} músicas no índice: {out}")
    print("Suba a pasta inteira para o seu site (https) e coloque o endereço da pasta no jogo.")


if __name__ == "__main__":
    main()
