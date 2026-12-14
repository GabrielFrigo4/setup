#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Desktop Guest Provisioners (Windows / macOS)
# ----------------------------------------------------------------
set -eu

_bootstrap_windows() {
	_ui_step "Aguardando OpenSSH (PowerShell) em ${_vm_user}@${_vm_ip}:${_ssh_port}..."
	_w=0
	_ssh_ok=0
	while [ "${_w}" -lt 45 ]; do
		if ssh -p "${_ssh_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_vm_user}@${_vm_ip}" "echo ok" > "/dev/null" 2>&1; then
			_ssh_ok=1
			break
		fi
		sleep 2; _w=$((_w + 1))
	done
	if [ "${_ssh_ok}" -eq 0 ]; then
		_ui_warn "OpenSSH do Windows ainda não respondeu em ${_vm_ip}:${_ssh_port}. Conclua o setup no console e execute 'wn bootstrap'."
		return 0
	fi

	_ui_step "Provisionando (${_prov_preset}) via PowerShell em ${_vm_user}@${_vm_ip}..."
	${_ssh_base} "${_vm_user}@${_vm_ip}" "powershell -NoProfile -ExecutionPolicy Bypass -Command -" << EOF
\$ErrorActionPreference = 'Stop'
\$pSh = '${_prov_shell}' -eq '1'
\$pPr = '${_prov_profile}' -eq '1'
\$pSc = '${_prov_setup_clone}' -eq '1'
\$pVt = '${_use_vault}' -eq '1'
if (\$pSh -or \$pPr -or \$pSc -or \$pVt) {
	if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
		if (Get-Command winget -ErrorAction SilentlyContinue) {
			winget install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements
			\$env:Path = "\$env:Path;C:\\Program Files\\Git\\cmd"
		} else {
			throw 'git e winget ausentes no guest Windows.'
		}
	}
	\$base = Join-Path \$env:USERPROFILE '.local\\share'
	New-Item -ItemType Directory -Path \$base -Force | Out-Null
	\$repos = @()
	if (\$pSc) { \$repos += 'setup' }
	if (\$pSh) { \$repos += 'shell' }
	if (\$pPr) { \$repos += 'profile' }
	foreach (\$r in \$repos) {
		\$dst = Join-Path \$base \$r
		if (Test-Path (Join-Path \$dst '.git')) { git -C \$dst pull --ff-only }
		else { git clone "https://github.com/GabrielFrigo4/\$r.git" \$dst }
	}
	if (\$pVt) {
		\$vdst = Join-Path \$base 'vault'
		if (-not (Test-Path (Join-Path \$vdst '.git'))) {
			try { git clone 'git@github.com:GabrielFrigo4/vault.git' \$vdst } catch {}
		}
	}
	if (\$pSh) {
		\$shWin = Join-Path \$base 'shell\\target\\windows\\install.ps1'
		\$shRoot = Join-Path \$base 'shell\\install.ps1'
		if (Test-Path \$shWin) { & \$shWin } elseif (Test-Path \$shRoot) { & \$shRoot }
	}
	if (\$pPr) {
		\$prWin = Join-Path \$base 'profile\\windows\\install.ps1'
		if (Test-Path \$prWin) { & \$prWin }
	}
}
EOF

	if [ "${_use_vault}" -eq 1 ]; then
		_vkey="$(_vm_find_vault_key || true)"
		if [ -n "${_vkey}" ]; then
			_ui_sub "Transferindo vault.key e destravando Vault no Windows..."
			_vk_b64="$(base64 < "${_vkey}" | tr -d '\r\n')"
			${_ssh_base} "${_vm_user}@${_vm_ip}" "powershell -NoProfile -ExecutionPolicy Bypass -Command -" << EOF
\$vdir = Join-Path \$env:USERPROFILE '.config\\vault'
New-Item -ItemType Directory -Path \$vdir -Force | Out-Null
\$vfile = Join-Path \$vdir 'vault.key'
[IO.File]::WriteAllBytes(\$vfile, [Convert]::FromBase64String('${_vk_b64}'))
\$vdst = Join-Path \$env:USERPROFILE '.local\\share\\vault'
if ((Test-Path (Join-Path \$vdst '.git')) -and (Get-Command git-crypt -ErrorAction SilentlyContinue)) {
	Push-Location \$vdst; try { git-crypt unlock \$vfile } finally { Pop-Location }
}
EOF
		fi
	fi
	_ui_ok "Environment provisionado com sucesso na VM (wn)!"
}
