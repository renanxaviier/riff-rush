@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
rem Riff Rush - importa todos os pacotes com notes.mid da pasta importar (GH3, GHW...) para RiffRush\songs
cd /d "%~dp0"
set "LOG=%~dp0importar_pacotes_log.txt"
set "PYTHONIOENCODING=utf-8"
set "PYTHONUNBUFFERED=1"
set "PATH=%LOCALAPPDATA%\Microsoft\WinGet\Links;%PATH%"
for /d %%D in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\Gyan.FFmpeg*") do (
    for /d %%E in ("%%D\ffmpeg-*") do set "PATH=%%E\bin;!PATH!"
)
set "VPY=%~dp0..\..\separador\venv\Scripts\python.exe"
if not exist "%VPY%" set "VPY=python"
title Riff Rush - importando pacotes (pode demorar alguns minutos)
echo Importando... acompanhe em %LOG%
echo ==== Inicio %date% %time% ==== > "%LOG%"
"%VPY%" "%~dp0importar_mid.py" "%~dp0..\..\importar" --saida "%~dp0..\songs" >> "%LOG%" 2>&1
echo ==== FIM %date% %time% ==== >> "%LOG%"
type "%LOG%"
timeout /t 15 >nul
