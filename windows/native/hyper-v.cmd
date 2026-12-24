@echo off
setlocal
rem ----------------------------------------------------------------
rem Recipe: Hyper-V Package Enablement
rem ----------------------------------------------------------------

net session >nul 2>&1
if errorlevel 1 (
    echo [X] Execute este script como Administrador.
    exit /b 1
)

pushd "%~dp0"

dir /b "%SystemRoot%\servicing\Packages\*Hyper-V*.mum" > "%TEMP%\hyper-v.txt" 2>nul
for /f "usebackq delims=" %%i in ("%TEMP%\hyper-v.txt") do (
    dism /online /norestart /add-package:"%SystemRoot%\servicing\Packages\%%i"
)
del "%TEMP%\hyper-v.txt" 2>nul

dism /online /enable-feature /featurename:Microsoft-Hyper-V /All /NoRestart
set "RC=%ERRORLEVEL%"
popd
if "%RC%"=="0" (
    echo [V] Hyper-V habilitado com sucesso.
    exit /b 0
)
if "%RC%"=="3010" (
    echo [!] Hyper-V habilitado; reinicie o Windows para concluir.
    exit /b 0
)
echo [X] Falha ao habilitar Hyper-V (codigo %RC%).
exit /b %RC%
endlocal
