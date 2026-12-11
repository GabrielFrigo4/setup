@echo off
setlocal
rem ----------------------------------------------------------------
rem Recipe: Windows Python Stack (Dynamic Latest - TUI, GUI & Docs)
rem ----------------------------------------------------------------

echo [*] Verificando runtime Python e utilitario uv...

rem --------------------------------
rem PYTHON RUNTIME
rem --------------------------------
set "PY_CMD="
python -c "import sys" >nul 2>&1 && set "PY_CMD=python"
if not defined PY_CMD py -3 -c "import sys" >nul 2>&1 && set "PY_CMD=py -3"

if not defined PY_CMD (
    where winget >nul 2>&1
    if errorlevel 1 (
        echo [!] Erro: Python e Winget nao encontrados no PATH do sistema.
        exit /b 1
    )
    echo [*] Resolvendo dinamicamente ultima versao Python via Winget...
    for /f "usebackq delims=" %%P in (`powershell -NoProfile -Command "(winget search --id Python.Python.3. --source winget | Select-String -Pattern 'Python\.Python\.3\.\d+' -AllMatches | ForEach-Object { $_.Matches.Value } | Sort-Object { [int]($_ -replace '.*\.(\d+)$','$1') } | Select-Object -Last 1)"`) do set "PY_PKG=%%P"
    if not defined PY_PKG (
        echo [!] Erro: Falha ao resolver dinamicamente a ultima versao do Python via Winget.
        exit /b 1
    )
    winget install --id "%PY_PKG%" --exact --accept-package-agreements --accept-source-agreements
    set "PY_CMD=py -3"
)

where uv >nul 2>&1
if errorlevel 1 (
    where winget >nul 2>&1 && winget install --id astral-sh.uv --accept-package-agreements --accept-source-agreements
)

rem --------------------------------
rem PYTHON PACKAGES
rem --------------------------------
echo [*] Sincronizando pacotes Python com %PY_CMD%...
%PY_CMD% -m pip install --upgrade pip >nul 2>&1
%PY_CMD% -m pip install --upgrade PyQt6 rich textual opencv-python-headless numpy Pillow python-docx tqdm ollama

%PY_CMD% -c "import PyQt6, rich, textual, cv2, numpy, PIL, docx, tqdm, ollama" >nul 2>&1
if errorlevel 1 (
    echo [!] Aviso: Falha ou instalacao pendente em um ou mais modulos Python.
    exit /b 1
)

echo [V] Stack Python completa instalada e validada com sucesso!
endlocal
