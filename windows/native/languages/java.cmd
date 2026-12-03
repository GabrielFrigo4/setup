@echo off
setlocal
rem ----------------------------------------------------------------
rem Recipe: Windows OpenJDK 25 Stack
rem ----------------------------------------------------------------

echo [*] Verificando runtime OpenJDK 25...

javac -version 2>&1 | findstr /R /C:" 25\." /C:" 25$" >nul 2>&1
if not errorlevel 1 (
    echo [V] OpenJDK 25 ja instalado.
    exit /b 0
)

rem --------------------------------
rem PACKAGE MANAGER DISPATCH
rem --------------------------------
where winget >nul 2>&1
if not errorlevel 1 (
    echo [*] Instalando OpenJDK 25 via Winget...
    winget install --id EclipseAdoptium.Temurin.25.JDK --exact --accept-package-agreements --accept-source-agreements
    if not errorlevel 1 (
        echo [V] OpenJDK 25 instalado com sucesso!
        exit /b 0
    )
    winget install --id Microsoft.OpenJDK.25 --exact --accept-package-agreements --accept-source-agreements
    if not errorlevel 1 (
        echo [V] OpenJDK 25 instalado com sucesso!
        exit /b 0
    )
)

where scoop >nul 2>&1
if not errorlevel 1 (
    echo [*] Instalando OpenJDK 25 via Scoop...
    call scoop bucket add java >nul 2>&1
    call scoop install openjdk25
    if not errorlevel 1 (
        echo [V] OpenJDK 25 instalado com sucesso!
        exit /b 0
    )
)

echo [!] Erro: Winget e Scoop nao encontrados ou falha ao instalar OpenJDK 25.
exit /b 1
endlocal
