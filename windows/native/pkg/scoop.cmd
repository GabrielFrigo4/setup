@echo off
setlocal
rem ----------------------------------------------------------------
rem Recipe: Scoop Package Manager & Curated Packages
rem ----------------------------------------------------------------

where scoop >nul 2>&1
if errorlevel 1 (
    echo [*] Instalando Scoop Package Manager...
    set "SCOOP_INST=%TEMP%\scoop-install.ps1"
    curl.exe -fsSL "https://get.scoop.sh" -o "%SCOOP_INST%"
    if errorlevel 1 (
        echo [X] Falha ao baixar instalador oficial do Scoop.
        exit /b 1
    )
    set "SCOOP_ARGS=-File "%SCOOP_INST%""
    net session >nul 2>&1
    if not errorlevel 1 set "SCOOP_ARGS=-File "%SCOOP_INST%" -RunAsAdmin"
    where pwsh >nul 2>&1
    if not errorlevel 1 (
        pwsh -NoProfile -ExecutionPolicy Bypass %SCOOP_ARGS%
    ) else (
        powershell -NoProfile -ExecutionPolicy Bypass %SCOOP_ARGS%
    )
    set "RC=%ERRORLEVEL%"
    del /q "%SCOOP_INST%" >nul 2>&1
    if not "%RC%"=="0" (
        echo [X] Instalacao do Scoop falhou (codigo %RC%).
        exit /b %RC%
    )
)

for %%b in (nonportable extras main nerd-fonts java) do (
    scoop bucket add %%b >nul 2>&1
)

scoop install grex pstools innounp winfetch winchecksec explorer-suite resource-hacker
scoop install uutils-coreutils binutils
scoop install stylua gopls nano sed emscripten
scoop install openjdk digital ghidra
scoop install fasm fasmg fasmarm

echo [V] Scoop e pacotes portateis configurados com sucesso!
endlocal
