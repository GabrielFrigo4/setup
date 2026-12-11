@echo off
setlocal
rem ----------------------------------------------------------------
rem Recipe: Windows OpenJDK Stack (Dynamic Latest)
rem ----------------------------------------------------------------

echo [*] Verificando runtime OpenJDK...

where javac >nul 2>&1
if not errorlevel 1 (
    echo [V] OpenJDK ja instalado.
    exit /b 0
)

rem --------------------------------
rem PACKAGE MANAGER DISPATCH
rem --------------------------------
where scoop >nul 2>&1
if not errorlevel 1 (
    echo [*] Instalando ultima release oficial do OpenJDK via Scoop...
    call scoop bucket add java >nul 2>&1
    call scoop install openjdk
    if not errorlevel 1 (
        echo [V] OpenJDK instalado com sucesso!
        exit /b 0
    )
)

where winget >nul 2>&1
if not errorlevel 1 (
    echo [*] Resolvendo dinamicamente ultima release Temurin JDK via Winget...
    for /f "usebackq delims=" %%I in (`powershell -NoProfile -Command "(winget search --id EclipseAdoptium.Temurin. --source winget | Select-String -Pattern 'EclipseAdoptium\.Temurin\.\d+\.JDK' -AllMatches | ForEach-Object { $_.Matches.Value } | Sort-Object { [int]($_ -replace '.*\.(\d+)\.JDK','$1') } | Select-Object -Last 1)"`) do set "JDK_PKG=%%I"
    if defined JDK_PKG (
        winget install --id "%JDK_PKG%" --exact --accept-package-agreements --accept-source-agreements
        if not errorlevel 1 (
            echo [V] OpenJDK ^(%JDK_PKG%^) instalado com sucesso!
            exit /b 0
        )
    )
)

echo [!] Erro: Nao foi possivel resolver/instalar o OpenJDK via Scoop ou Winget.
exit /b 1
endlocal
