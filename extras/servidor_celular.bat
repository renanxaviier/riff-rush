@echo off
chcp 65001 >nul
rem Riff Rush - servidor para o celular: instalar o APK e baixar as musicas pelo Wi-Fi ou Tailscale
title Riff Rush - servidor para o celular (deixe aberto)
cd /d "%~dp0"
set "PYTHONIOENCODING=utf-8"
set "PYTHONUNBUFFERED=1"
set "VPY=%~dp0separador\venv\Scripts\python.exe"
if not exist "%VPY%" set "VPY=python"
"%VPY%" "%~dp0RiffRush\ferramentas\servidor_celular.py" --porta 8000
pause
