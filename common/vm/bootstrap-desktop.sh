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
		_bw_ssh="ssh"; _bw_kh="/dev/null"
		case "$(uname -s 2> "/dev/null" || echo "")" in MINGW*|MSYS*|CYGWIN*) _bw_kh="NUL" ;; esac
		if MSYS2_ARG_CONV_EXCL="*" "${_bw_ssh}" -p "${_ssh_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o "UserKnownHostsFile=${_bw_kh}" -o "GlobalKnownHostsFile=${_bw_kh}" -o LogLevel=ERROR "${_vm_user}@${_vm_ip}" "echo ok" > "/dev/null" 2>&1; then
			_ssh_ok=1
			break
		fi
		sleep 2; _w=$((_w + 1))
	done
	if [ "${_ssh_ok}" -eq 0 ]; then
		_ui_warn "OpenSSH do Windows ainda não respondeu em ${_vm_ip}:${_ssh_port}. Conclua o setup no console e execute 'wn bootstrap'."
		return 0
	fi

	_ui_step "Provisionando (${_prov_preset}) via PowerShell 7 + MSYS2 em ${_vm_user}@${_vm_ip}..."
	${_ssh_base} "${_vm_user}@${_vm_ip}" "powershell -NoProfile -ExecutionPolicy Bypass -Command -" << EOF
\$ErrorActionPreference = 'Stop'
\$pSh = '${_prov_shell}' -eq '1'
\$pPr = '${_prov_profile}' -eq '1'
\$pSc = '${_prov_setup_clone}' -eq '1'
\$pVt = '${_use_vault}' -eq '1'
\$hasWg = [bool](Get-Command winget -ErrorAction SilentlyContinue)
if (-not (Get-Command pwsh -ErrorAction SilentlyContinue) -and \$hasWg) {
	winget install --id Microsoft.PowerShell -e --silent --accept-package-agreements --accept-source-agreements
}
\$pwsh7 = 'C:\Program Files\PowerShell\7\pwsh.exe'
if (Test-Path \$pwsh7) {
	try {
		New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value \$pwsh7 -PropertyType String -Force | Out-Null
		Restart-Service sshd -ErrorAction SilentlyContinue
	} catch {}
}
if (\$pSh -or \$pPr -or \$pSc -or \$pVt) {
	if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
		if (\$hasWg) { winget install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements }
		else { throw 'git e winget ausentes no guest Windows.' }
	}
	if (-not (Test-Path 'C:\msys64\usr\bin\sh.exe') -and \$hasWg) {
		winget install --id MSYS2.MSYS2 -e --silent --accept-package-agreements --accept-source-agreements
	}
	\$env:Path = "\$env:Path;C:\Program Files\PowerShell\7;C:\Program Files\Git\cmd;C:\msys64\ucrt64\bin;C:\msys64\usr\bin"
	\$base = Join-Path \$env:USERPROFILE '.local\share'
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
	\$msysSh = 'C:\msys64\usr\bin\sh.exe'
	if (\$pSh) {
		if (Test-Path \$msysSh) {
			\$env:SHELL_CONTEXT = 'server'
			& \$msysSh "\$base/shell/install.sh"
		} else {
			\$psProf = Join-Path \$base 'shell\target\windows\powershell\Microsoft.PowerShell_profile.ps1'
			if (Test-Path \$psProf) {
				\$dstProf = Join-Path \$env:USERPROFILE 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1'
				New-Item -ItemType Directory -Path (Split-Path \$dstProf) -Force | Out-Null
				Copy-Item -Force \$psProf \$dstProf
			}
		}
	}
	if (\$pPr -and (Test-Path \$msysSh) -and (Test-Path (Join-Path \$base 'profile\profile.sh'))) {
		& \$msysSh "\$base/profile/profile.sh" sync
	}
	if (\$pSc -and (Test-Path \$pwsh7) -and (Test-Path (Join-Path \$base 'setup\windows\native\setup.ps1'))) {
		try { & \$pwsh7 -NoProfile -ExecutionPolicy Bypass -File (Join-Path \$base 'setup\windows\native\setup.ps1') } catch {}
	}
}
EOF

	if [ "${_use_vault}" -eq 1 ]; then
		_vkey="$(_vm_find_vault_key || true)"
		if [ -n "${_vkey}" ]; then
			_ui_sub "Transferindo vault.key e destravando Vault no Windows..."
			_vk_b64="$(base64 < "${_vkey}" | tr -d '\r\n')"
			${_ssh_base} "${_vm_user}@${_vm_ip}" "powershell -NoProfile -ExecutionPolicy Bypass -Command -" << EOF
\$vdir = Join-Path \$env:USERPROFILE '.config\vault'
New-Item -ItemType Directory -Path \$vdir -Force | Out-Null
\$vfile = Join-Path \$vdir 'vault.key'
[IO.File]::WriteAllBytes(\$vfile, [Convert]::FromBase64String('${_vk_b64}'))
\$vdst = Join-Path \$env:USERPROFILE '.local\share\vault'
if ((Test-Path (Join-Path \$vdst '.git')) -and (Get-Command git-crypt -ErrorAction SilentlyContinue)) {
	Push-Location \$vdst; try { git-crypt unlock \$vfile } finally { Pop-Location }
}
EOF
		fi
	fi
	_ui_ok "Environment provisionado com sucesso na VM (wn)!"
}
