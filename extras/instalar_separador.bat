@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
rem ==================================================================
rem  Riff Rush - instala o separador de trilhas (Demucs 6 trilhas)
rem  Cria um ambiente Python isolado em "Guitar Play\separador\venv"
rem  e testa separando uma musica. Tudo vai para instalar_log.txt
rem ==================================================================
cd /d "%~dp0"
set "LOG=%~dp0instalar_log.txt"
echo ==== Inicio %date% %time% ==== > "%LOG%"
title Riff Rush - instalando separador (pode fechar quando terminar)
echo Instalando o separador de trilhas. Isso pode levar alguns minutos...
echo Acompanhe em: %LOG%

rem ---------- 1. achar um Python compativel (3.12, 3.11, 3.13, 3.10) ----------
set "PY="
for %%V in (3.12 3.11 3.13 3.10) do (
    if not defined PY (
        py -%%V -c "import sys" >nul 2>&1 && set "PY=py -%%V"
    )
)
if not defined PY (
    python -c "import sys; assert (3,10) <= sys.version_info[:2] <= (3,13)" >nul 2>&1 && set "PY=python"
)
if not defined PY (
    echo [1] Python compativel nao encontrado. Instalando Python 3.12 pelo winget... >> "%LOG%"
    winget install -e --id Python.Python.3.12 --scope user --silent --accept-package-agreements --accept-source-agreements >> "%LOG%" 2>&1
    if exist "%LOCALAPPDATA%\Programs\Python\Python312\python.exe" set PY="%LOCALAPPDATA%\Programs\Python\Python312\python.exe"
    if not defined PY (
        py -3.12 -c "import sys" >nul 2>&1 && set "PY=py -3.12"
    )
)
if not defined PY (
    echo ERRO: nao consegui encontrar nem instalar o Python. >> "%LOG%"
    echo ==== FALHOU ==== >> "%LOG%"
    exit /b 1
)
echo [1] Python: !PY! >> "%LOG%"
!PY! --version >> "%LOG%" 2>&1

rem ---------- 2. ambiente isolado ----------
if not exist "venv\Scripts\python.exe" (
    echo [2] Criando ambiente... >> "%LOG%"
    !PY! -m venv venv >> "%LOG%" 2>&1
)
set "VPY=%~dp0venv\Scripts\python.exe"
if not exist "%VPY%" (
    echo ERRO: nao consegui criar o ambiente Python. >> "%LOG%"
    echo ==== FALHOU ==== >> "%LOG%"
    exit /b 1
)
"%VPY%" -m pip install --upgrade pip wheel >> "%LOG%" 2>&1

rem ---------- 3. PyTorch com placa NVIDIA (CUDA), com alternativas ----------
echo [3] Instalando PyTorch (CUDA)... >> "%LOG%"
"%VPY%" -m pip install torch==2.8.0 torchaudio==2.8.0 --index-url https://download.pytorch.org/whl/cu128 >> "%LOG%" 2>&1
"%VPY%" -c "import torch, torchaudio" >nul 2>&1
if errorlevel 1 (
    echo [3] Versao fixa falhou, tentando a mais recente com CUDA... >> "%LOG%"
    "%VPY%" -m pip install torch torchaudio --index-url https://download.pytorch.org/whl/cu128 >> "%LOG%" 2>&1
)
"%VPY%" -c "import torch, torchaudio" >nul 2>&1
if errorlevel 1 (
    echo [3] CUDA falhou, instalando versao so de CPU... >> "%LOG%"
    "%VPY%" -m pip install torch torchaudio >> "%LOG%" 2>&1
)

rem ---------- 4. Demucs e apoio ----------
echo [4] Instalando Demucs... >> "%LOG%"
"%VPY%" -m pip install demucs soundfile numpy scipy >> "%LOG%" 2>&1

rem ---------- 5. conferencia ----------
echo [5] Conferindo... >> "%LOG%"
"%VPY%" -c "import torch, torchaudio, demucs; print('torch', torch.__version__, '| torchaudio', torchaudio.__version__, '| demucs', demucs.__version__); print('GPU:', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'NAO (vai usar CPU)')" >> "%LOG%" 2>&1
if errorlevel 1 (
    echo ERRO: pacotes nao carregaram. >> "%LOG%"
    echo ==== FALHOU ==== >> "%LOG%"
    exit /b 1
)

rem ---------- 6. teste: separa uma musica (baixa o modelo na primeira vez) ----------
set "TESTE=%~dp0..\RiffRush\songs\Smash Mouth - All Star\song.mp3"
echo [6] Teste de separacao: %TESTE% >> "%LOG%"
echo inicio_teste %time% >> "%LOG%"
"%VPY%" -m demucs -n htdemucs_6s -o "%~dp0teste" "%TESTE%" >> "%LOG%" 2>&1
echo fim_teste %time% >> "%LOG%"
if exist "%~dp0teste\htdemucs_6s\song\guitar.wav" (
    echo ==== PRONTO ==== >> "%LOG%"
) else (
    echo ERRO: a separacao de teste nao gerou guitar.wav >> "%LOG%"
    echo ==== FALHOU ==== >> "%LOG%"
)
echo Terminou. Pode fechar esta janela.
timeout /t 15 >nul
