# 🪟 Windows — Ferramentas Nativas & Subsistema MSYS2

> Diretório raiz de provisionamento para o sistema operacional Windows, organizado por ambiente de execução.

---

## 🎯 Finalidade

Reúne o ferramental de provisionamento para Windows, dividido em dois ambientes essenciais:

- **`native/`**: Pacotes declarativos via Winget (`winget.json`) e Scoop idempotente, engenharia reversa, atalhos PowerShell, Hyper-V e registro do Windows.
- **`msys2/`**: Subsistema UNIX nativo UCRT64 (7 receitas temáticas padronizadas com `core/ui.sh`).

> ℹ️ **Ambiente WSL2:** Como o WSL2 executa um kernel Linux real, as receitas para distribuições WSL residem em [`../linux/wsl/`](../linux/wsl/README.md).

---

## 📂 Contextos Operacionais

| Contexto                          | Tipo                | Descrição                                                                           |
| :-------------------------------- | :------------------ | :---------------------------------------------------------------------------------- |
| **[`native/`](native/README.md)** | Ferramentas Nativas | Manifesto `winget.json`, Scoop, engenharia reversa, registro, Hyper-V e `setup.ps1` |
| **[`msys2/`](msys2/README.md)**   | Subsistema UCRT64   | 7 receitas temáticas de compilação GNU/LLVM, linguagens e bibliotecas nativas       |

---

## 🚀 Como Navegar

Para acessar as ferramentas nativas de desenvolvimento, pacotes e segurança no Windows, acesse [`native/`](native/README.md).

---

## 🧭 Ordem Canônica do `PATH`

O script [`native/setup.ps1`](native/setup.ps1) normaliza e deduplica automaticamente o `PATH` do usuário (`HKCU:\Environment`), removendo a raiz `C:\msys64` e posicionando a pilha MSYS2 UCRT64 após ferramentas nativas do Windows (`Python`, `Go`, `Nu`) e imediatamente antes de `scoop\shims` e `GnuWin32\bin`:

1. `C:\msys64\ucrt64\bin`
2. `C:\msys64\usr\local\bin`
3. `C:\msys64\usr\bin`

Essa precedência evita sombreamento de `python`, `find.exe`, `sort.exe`, `ssh.exe` e `tar.exe` no shell nativo do Windows, impede que binários `make.exe`/`sh.exe` do Scoop ou BusyBox sombreiem o toolchain POSIX do MSYS2 e evita falhas em wrappers `winpty` de ferramentas UCRT64 (`node`, `prettier`).
