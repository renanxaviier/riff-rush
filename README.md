<p align="center">
  <img src="docs/assets/may_3_overdrive.webp" height="260" alt="May, guitarrista do Riff Rush">
</p>

<h1 align="center">RIFF RUSH</h1>
<p align="center"><b>Um jogo de guitarra com cheiro de palco, para Android e PC, feito em Godot.</b><br>
Cinco pistas, fogo nos trilhos e o público pulando no seu ritmo.</p>

<p align="center"><a href="https://renanxaviier.github.io/riff-rush/"><b>🔥 Ver a página do projeto</b></a> ·
<a href="https://github.com/renanxaviier/riff-rush/releases/latest"><b>⬇️ Baixar a versão mais recente</b></a></p>

> [!IMPORTANT]
> **Projeto pessoal, sem fins comerciais.** Este repositório **não distribui músicas, áudios nem charts**.
> A pasta `songs/` vem vazia de propósito: cada pessoa usa os próprios arquivos.
> Nomes de músicas e bandas que aparecerem pertencem aos seus donos.

---

## O jogo

| | |
|---|---|
| **Jogabilidade** | 5 pistas com notas, acordes, sustains, HOPOs, taps e notas abertas. Toque na tela ou controle de PS5. |
| **Especial** | Frases douradas enchem a barra; no especial, pontos em dobro, trilhos em chamas e lança-chamas no palco. |
| **Show** | Termômetro do público (com derrota), multiplicador até x4, estrelas, recordes e telas de resultado. |
| **Banda** | MAY, LEO, LUCAS e BIA, cada um com 5 poses animadas (parado, tocando, overdrive, erro, vitória). |
| **Multiplayer** | Duelo contra um amigo pelo Wi-Fi ou pela internet (servidor leve no PC, via Tailscale). |
| **Versões** | **Lite** para Android e **PC Lite** para Windows, publicadas em [Releases](https://github.com/renanxaviier/riff-rush/releases). Vêm sem nenhuma música. |
| **Músicas** | Quem tem as próprias músicas com chart abre o **servidor de músicas** no PC e escolhe no jogo quais baixar (Wi-Fi ou Tailscale). |
| **Conta** | Opcional: entrar com Google salva recordes na nuvem e mostra o ranking por música. Só apelido e resultados vão para o servidor. |
| **Formatos** | Lê `.chart` do Clone Hero e importa `notes.mid` (seções, Star Power, HOPO/strum forçado, trilhas separadas). |

## Baixar

Na página de [Releases](https://github.com/renanxaviier/riff-rush/releases/latest):

- **`RiffRush_Lite.apk`**: Android. Instale e abra (pode ser preciso permitir "instalar apps desconhecidos").
- **`RiffRush_PC_Lite.zip`**: Windows. Descompacte e abra o `RiffRush.exe`.

Os dois vêm **sem músicas**. Para jogar, use as suas: coloque as pastas em `songs/` (PC) ou baixe do seu PC pelo
**servidor de músicas** (Ajustes → Servidor de músicas → Escolher músicas).

## Ferramentas (`ferramentas/`)

- **`criar_charts.py`**: gera charts a partir de MP3s. Separa a guitarra com o Demucs (opcional), acha o compasso e as partes da música
  (Intro, Verso, Refrão, Solo, Final), lê o contorno do riff e aplica regras de chart:
  Resolution 192, grade 1/4→1/32 com tercinas, 2 s de silêncio inicial, HOPO ≤ 1/12, acordes ergonômicos,
  sustain ≥ 200 ms com respiro, Star Power a cada ~16 compassos e densidade tocável por dificuldade.
- **`importar_mid.py`**: converte pastas com `notes.mid` para `.chart` e junta as trilhas de áudio (backing + guitarra).
- **`servidor_celular.py`**: servidor de músicas. Serve as **suas** músicas do PC para o celular (Wi-Fi ou Tailscale), com descoberta automática; no jogo você escolhe quais baixar.

## Como rodar

```bash
git clone https://github.com/renanxaviier/riff-rush.git
```

1. Abra o `project.godot` no **Godot 4.7**.
2. Coloque suas músicas em `songs/` (uma pasta por música: `notes.chart` ou `notes.mid`, áudio e `song.ini`).
3. Aperte **F5**. Para o celular, use **Projeto → Exportar** e escolha **Android** ou **Android Lite**.

Para as ferramentas em Python: `pip install numpy scipy` e `ffmpeg` no PATH. O Demucs (separação da guitarra) é opcional:
`pip install torch torchaudio demucs`. Os `.bat` em `extras/` automatizam isso no Windows.

## Estrutura

```
scripts/      lógica do jogo (GDScript): partida, menu, rede, leitura de charts, sincronização
scenes/       cenas do Godot
art/          personagens, palco, público, fogo, texturas de interface, ícones e fontes
ferramentas/  gerador de charts, importador de .mid e servidor para o celular
docs/         página do projeto (GitHub Pages)
songs/        vazia — suas músicas vão aqui
```

## Créditos e licenças

- **Código**: licença MIT (ver `LICENSE`).
- **Personagens, palco e arte**: direção de arte do projeto. Todos os direitos reservados; não reutilize sem autorização.
- **Fontes**: Anton (SIL Open Font License) e Roboto (Apache 2.0), licenças em `art/fonts/`.
- **Separação de áudio**: [Demucs](https://github.com/facebookresearch/demucs) (MIT), usado apenas localmente pelas ferramentas.
