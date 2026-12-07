@echo off
title 2bib Check-up - diagnostic et entretien du PC
set "DOSSIER=%~dp0"
if not exist "%DOSSIER%2bib-check-up.ps1" (
    echo.
    echo  ERREUR : le fichier 2bib-check-up.ps1 est introuvable.
    echo  Si vous avez ouvert ce fichier directement depuis le ZIP :
    echo  clic droit sur le ZIP, "Extraire tout", puis relancez
    echo  2bib-check-up.bat depuis le dossier extrait.
    echo.
    pause
    exit /b 1
)
:: Relance automatiquement en administrateur si besoin
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Demande des droits administrateur...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
:: Lance le script avec Windows PowerShell 5.1 (present sur tous les Windows)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%DOSSIER%2bib-check-up.ps1"
