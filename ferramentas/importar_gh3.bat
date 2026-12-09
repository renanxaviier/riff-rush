@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
rem Riff Rush - importa as musicas com notes.mid da pasta importar\GH3 para RiffRush\songs
cd /d "%~dp0"
set "LOG=%~dp0importar_gh3_log.txt"
set "PYTHONIOENCODING=utf-8"
set "PYTHONUNBUFFERED=1"
set "VPY=%~dp0..\..\separador\venv\Scripts\python.exe"
if not exist "%VPY%" set "VPY=python"
title Riff Rush - importando GH3
echo ==== Inicio %date% %time% ==== > "%LOG%"
"%VPY%" "%~dp0importar_mid.py" "%~dp0..\..\importar\GH3" --saida "%~dp0..\songs" >> "%LOG%" 2>&1
echo ==== FIM %date% %time% ==== >> "%LOG%"
type "%LOG%"
timeout /t 15 >nul
