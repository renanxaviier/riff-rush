@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
rem ==================================================================
rem  Riff Rush - cria os charts das musicas da pasta "importar"
rem  Usa o separador (Demucs) se ele estiver instalado em Guitar Play\separador.
rem  Pode arrastar arquivos/pastas em cima deste .bat para gerar so eles.
rem ==================================================================
cd /d "%~dp0"
set "LOG=%~dp0criar_charts_log.txt"
echo ==== Inicio %date% %time% ==== > "%LOG%"
title Riff Rush - criando charts
set "PYTHONIOENCODING=utf-8"
set "PYTHONUNBUFFERED=1"
set "VPY=%~dp0..\..\separador\venv\Scripts\python.exe"
if not exist "%VPY%" set "VPY=python"
rem ---------- ffmpeg (lê os MP3) ----------
set "PATH=%LOCALAPPDATA%\Microsoft\WinGet\Links;%PATH%"
where ffmpeg >nul 2>&1
if errorlevel 1 (
    echo Instalando ffmpeg pelo winget... >> "%LOG%"
    winget install -e --id Gyan.FFmpeg --scope user --silent --accept-package-agreements --accept-source-agreements >> "%LOG%" 2>&1
    for /d %%D in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\Gyan.FFmpeg*") do (
        for /d %%E in ("%%D\ffmpeg-*") do set "PATH=%%E\bin;!PATH!"
    )
)
where ffmpeg >> "%LOG%" 2>&1

set "ALVO=%*"
if "%ALVO%"=="" set ALVO="%~dp0..\..\importar"
echo Gerando charts... acompanhe em %LOG%
"%VPY%" "%~dp0criar_charts.py" %ALVO% --saida "%~dp0..\songs" --cache "%~dp0..\..\separador\cache" >> "%LOG%" 2>&1
type "%LOG%"
echo.
echo Pronto. Abra o Godot e exporte o APK de novo para levar as musicas ao celular.
pause
