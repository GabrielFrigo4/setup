#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Multiplatform System & Provisioning Doctor
# ----------------------------------------------------------------
set -eu

_repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_repo_root}/core/ui.sh"
. "${_repo_root}/core/detect.sh"

_warn=0

_check_cmd() {
	if command -v "$1" > "/dev/null" 2>&1; then
		_ui_ok "$2 ($1): instalado"
	else
		_ui_warn "$2 ($1): ausente"
		_warn=$((_warn + 1))
	fi
}

_ui_banner "Setup Doctor — Diagnóstico Multiplataforma"
_ui_info "SO: ${DETECTED_OS} | Distro: ${DETECTED_DISTRO} | Family: ${DETECTED_DISTRO_FAMILY} | Pkg: ${DETECTED_PKG_MGR} | TTY: ${DETECTED_CONSOLE_FONT}"

### ================================
### FERRAMENTAS ESSENCIAIS
### ================================
_ui_step "1. Ferramentas essenciais do ecossistema"
_check_cmd "git" "Controle de versão"
_check_cmd "curl" "Download & HTTP"
_check_cmd "python3" "Auditorias estáticas"
_check_cmd "prettier" "Formatador Markdown/JSON"

### ================================
### ELEVACAO DE PRIVILEGIOS
### ================================
_ui_step "2. Mecanismo de elevação administrativa"
if command -v doas > "/dev/null" 2>&1; then
	_ui_ok "Elevação preferencial ativa: doas"
elif command -v sudo > "/dev/null" 2>&1; then
	_ui_ok "Elevação ativa: sudo"
elif [ "$(id -u)" -eq 0 ]; then
	_ui_info "Sessão root direta ativa"
else
	_ui_err "Nenhum elevador (doas/sudo) encontrado!"
	_warn=$((_warn + 1))
fi

### ================================
### DIAGNOSTICO POR PLATAFORMA
### ================================
_ui_step "3. Subsistema gráfico, áudio, storage e containers (${DETECTED_OS})"
if [ "${DETECTED_OS}" = "freebsd" ]; then
	if [ -x "/usr/libexec/flua" ]; then
		_flua_ver="$(/usr/libexec/flua -e 'io.write(_VERSION)' 2> "/dev/null" || echo "desconhecida")"
		_flua_mods="$(/usr/libexec/flua -e 'local r={} for _,m in ipairs({"jail","ucl","lfs","hash","fbsd","freebsd.kenv","freebsd.sys.linker"}) do if pcall(require,m) then r[#r+1]=m end end io.write(table.concat(r,","))' 2> "/dev/null" || true)"
		_ui_ok "FreeBSD-flua (/usr/libexec/flua, ${_flua_ver}): módulos [${_flua_mods:-nenhum}]"
	else
		_ui_warn "FreeBSD-flua (/usr/libexec/flua) ausente (verifique pacote pkgbase FreeBSD-flua)"
		_warn=$((_warn + 1))
	fi
	if command -v zpool > "/dev/null" 2>&1; then
		_pools="$(zpool list -H -o name,health 2> "/dev/null" | tr '\n' ' ' || true)"
		_arc="$(sysctl -n vfs.zfs.arc.max 2> "/dev/null" || echo "desconhecido")"
		_ui_ok "ZFS pools: ${_pools:-nenhum} | ARC max: ${_arc}"
	fi
	if ls /dev/dsp* > "/dev/null" 2>&1; then
		_ui_ok "Áudio OSS nativo detectado (/dev/dsp*)"
	else
		_ui_warn "Dispositivos OSS (/dev/dsp*) ausentes"
		_warn=$((_warn + 1))
	fi
	pgrep -x sndiod > "/dev/null" 2>&1 && _ui_ok "Daemon sndiod ativo" || _ui_info "Daemon sndiod inativo"
	[ -e "/dev/dri/renderD128" ] && _ui_ok "DRM GPU (/dev/dri/renderD128) presente" || _ui_info "Nó DRM renderD128 não detectado"
	command -v vainfo > "/dev/null" 2>&1 && _ui_ok "VA-API disponível (vainfo)" || _ui_info "vainfo ausente"
	for _ct in vm bastille podman; do
		command -v "${_ct}" > "/dev/null" 2>&1 && _ui_ok "Virtualização/Container (${_ct}): disponível" || _ui_info "${_ct}: não instalado"
	done
	if [ -f "/usr/local/etc/rc.d/bastille" ]; then
		if grep -Eq 'jailsdir\}[/"]*\*' "/usr/local/etc/rc.d/bastille" 2> "/dev/null"; then
			_ui_warn "Drift em /usr/local/etc/rc.d/bastille (glob de jailsdir sem patch; rode setup freebsd/container/bastille.sh)"
			_warn=$((_warn + 1))
		else
			_ui_ok "Patch rc.d do Bastille íntegro"
		fi
	fi
	for _df in /etc/devd/*.conf /usr/local/etc/devd/*.conf; do
		[ -f "${_df}" ] || continue
		if grep -Eq 'virtual_oss_cmd[[:space:]]+/dev/\$\(sysrc' "${_df}" 2> "/dev/null"; then
			_ui_warn "Drift em ${_df} (virtual_oss_cmd sem guard; rode setup hosts/vostro3520-freebsd.sh)"
			_warn=$((_warn + 1))
		fi
	done
elif [ "${DETECTED_OS}" = "linux" ]; then
	_session="${XDG_SESSION_TYPE:-unknown}"
	if [ "${_session}" = "wayland" ]; then
		_ui_ok "Sessão gráfica Wayland nativa ativa"
	else
		_ui_info "Sessão gráfica atual: ${_session}"
	fi
	if command -v vainfo > "/dev/null" 2>&1 || [ -e "/dev/dri/renderD128" ]; then
		_ui_ok "Aceleração gráfica DRM/VA-API detectada"
	else
		_ui_info "Aceleração DRM/VA-API direta não detectada"
	fi
	if command -v wpctl > "/dev/null" 2>&1 || command -v pactl > "/dev/null" 2>&1; then
		_ui_ok "Subsistema de áudio PipeWire/PulseAudio ativo"
	elif [ "${_session}" = "wayland" ] || [ "${_session}" = "x11" ] || { [ -z "${SSH_CONNECTION:-}" ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; }; then
		_ui_warn "PipeWire/PulseAudio (wpctl/pactl) não encontrado"
		_warn=$((_warn + 1))
	else
		_ui_info "Ambiente headless/TTY: áudio gráfico opcional"
	fi
	for _ct in incus podman docker virsh; do
		command -v "${_ct}" > "/dev/null" 2>&1 && _ui_ok "Container/VM (${_ct}): disponível" || _ui_info "${_ct}: não instalado"
	done
	if [ "${DETECTED_DISTRO_FAMILY}" = "arch" ] || [ "${DETECTED_PKG_MGR}" = "pacman" ]; then
		if [ "${DETECTED_DISTRO}" = "artix" ]; then
			command -v rc-service > "/dev/null" 2>&1 && _ui_ok "Init OpenRC (Artix, systemd-free): rc-service disponível" || _ui_info "Artix detectado: verifique utilitários OpenRC (rc-service/rc-update)"
		elif command -v systemctl > "/dev/null" 2>&1; then
			_ui_ok "Init systemd (Arch): systemctl disponível"
		fi
	fi
elif [ "${DETECTED_OS}" = "openbsd" ]; then
	[ -f "/etc/doas.conf" ] && _ui_ok "/etc/doas.conf presente" || _ui_info "/etc/doas.conf ausente"
	for _oc in pkg_add got xenodm vmctl; do
		command -v "${_oc}" > "/dev/null" 2>&1 && _ui_ok "Utilitário OpenBSD (${_oc}): disponível" || _ui_info "${_oc}: não instalado"
	done
elif [ "${DETECTED_OS}" = "netbsd" ]; then
	{ [ -f "/usr/pkg/etc/doas.conf" ] || command -v sudo > "/dev/null" 2>&1; } && _ui_ok "Elevação configurada (doas/sudo)" || _ui_info "doas/sudo não configurados"
	for _nc in pkgin got nvmmctl; do
		command -v "${_nc}" > "/dev/null" 2>&1 && _ui_ok "Utilitário NetBSD (${_nc}): disponível" || _ui_info "${_nc}: não instalado"
	done
elif [ "${DETECTED_OS}" = "macos" ]; then
	xcode-select -p > "/dev/null" 2>&1 && _ui_ok "Xcode Command Line Tools: ativo" || _ui_info "Xcode CLT ausente"
	for _mc in brew got; do
		command -v "${_mc}" > "/dev/null" 2>&1 && _ui_ok "Utilitário macOS (${_mc}): disponível" || _ui_info "${_mc}: não instalado"
	done
elif [ "${DETECTED_OS}" = "windows" ]; then
	_ui_info "Ambiente Windows (${MSYSTEM:-native})"
	_win_sys32="/c/Windows/System32"
	if [ -e "${_win_sys32}/WinHvPlatform.dll" ]; then
		_ui_ok "WHPX (Windows Hypervisor Platform): WinHvPlatform.dll presente"
	else
		_ui_warn "WHPX (Windows Hypervisor Platform): WinHvPlatform.dll ausente"
		_warn=$((_warn + 1))
	fi
	_qemu_bin="$(command -v qemu-system-x86_64 2> "/dev/null" || command -v qemu-system-x86_64.exe 2> "/dev/null" || true)"
	[ -z "${_qemu_bin}" ] && [ -x "/c/Program Files/qemu/qemu-system-x86_64.exe" ] && _qemu_bin="/c/Program Files/qemu/qemu-system-x86_64.exe"
	if [ -n "${_qemu_bin}" ]; then
		_whpx_accel=""
		"${_qemu_bin}" -accel help 2> "/dev/null" | grep -qi "whpx" && _whpx_accel=" (accel whpx ativo)" || true
		_ui_ok "QEMU (${_qemu_bin}): disponível${_whpx_accel}"
	else
		_ui_warn "QEMU (qemu-system-x86_64): ausente"
		_warn=$((_warn + 1))
	fi
	_ssh_bin="$(command -v ssh 2> "/dev/null" || true)"
	if [ -x "${_win_sys32}/OpenSSH/ssh.exe" ]; then
		_ui_ok "OpenSSH nativo (${_win_sys32}/OpenSSH/ssh.exe): disponível (ativo: ${_ssh_bin:-nenhum})"
	elif [ -n "${_ssh_bin}" ]; then
		_ui_ok "OpenSSH (${_ssh_bin}): disponível"
	else
		_ui_warn "OpenSSH (ssh): ausente"
		_warn=$((_warn + 1))
	fi
	_msys_root="${MSYS2_ROOT:-C:\\msys64}"
	if [ -n "${MSYSTEM:-}" ] || [ -d "/c/msys64" ]; then
		_pac_st="ausente"
		command -v pacman > "/dev/null" 2>&1 && _pac_st="pacman ativo"
		_ui_ok "MSYS2 (${MSYSTEM:-host}, ${_msys_root}): ${_pac_st}"
	else
		_ui_warn "MSYS2: ausente"
		_warn=$((_warn + 1))
	fi
	_py_bin="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || true)"
	if [ -n "${_py_bin}" ]; then
		_py_ver="$("${_py_bin}" --version 2>&1 | head -n 1 || true)"
		_ui_ok "Python (${_py_ver}): ${_py_bin}"
	else
		_ui_warn "Python: ausente"
		_warn=$((_warn + 1))
	fi
	_sh_list=""
	for _ws in pwsh pwsh.exe nu nu.exe zsh bash sh fish; do
		command -v "${_ws}" > "/dev/null" 2>&1 && _sh_list="${_sh_list:+${_sh_list}, }${_ws}"
	done
	_clink_st="sem Clink"
	if command -v clink > "/dev/null" 2>&1 || [ -d "/c/Program Files (x86)/clink" ] || [ -d "/c/Program Files/clink" ] || { [ -n "${LOCALAPPDATA:-}" ] && [ -d "${LOCALAPPDATA}/clink" ]; }; then
		_clink_st="com Clink"
	fi
	command -v cmd.exe > "/dev/null" 2>&1 && _sh_list="${_sh_list:+${_sh_list}, }cmd.exe (${_clink_st})"
	_ui_ok "Shells instalados: ${_sh_list:-nenhum}"
	for _wc in winget.exe scoop wsl.exe; do
		command -v "${_wc}" > "/dev/null" 2>&1 && _ui_ok "Ferramenta Windows (${_wc}): disponível" || _ui_info "${_wc}: ausente"
	done
fi

echo ""
if [ "${_warn}" -eq 0 ]; then
	_ui_ok "Setup Doctor: sistema verificado sem pendências críticas!"
else
	_ui_warn "Setup Doctor: diagnóstico concluído com ${_warn} observação(ões)."
fi
