#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Setup Orchestrator
# ----------------------------------------------------------------
set -eu

if [ -n "${SETUP_DIR:-}" ] && [ -d "${SETUP_DIR}" ]; then
	_repo_root="${SETUP_DIR}"
else
	case "${0}" in
		-*|"") _script_dir="" ;;
		*/*)  _script_dir="${0%/*}" ;;
		*)    _script_dir="." ;;
	esac
	[ -n "${_script_dir}" ] && [ -d "${_script_dir}" ] && _repo_root="$(cd "${_script_dir}" && pwd)" || _repo_root="${PWD}"
fi

. "${_repo_root}/core/ui.sh"
. "${_repo_root}/core/elevate.sh"
. "${_repo_root}/core/detect.sh"
. "${_repo_root}/core/perms.sh"
. "${_repo_root}/core/menu.sh"
_self_heal_perms "${_repo_root}"

_dry_run=0; _profile=""
for _arg in "$@"; do
	case "${_arg}" in
		--dry-run) _dry_run=1 ;;
		--profile=*)
			_cand="${_arg#*=}"
			if _validate_profile_spec "${_cand}"; then _profile="${_cand}"
			else _ui_err "Perfil inválido: ${_cand}"; exit 1; fi ;;
		--host=*) HOST_PROFILE="${_arg#*=}" ;;
		audit) PYTHONPYCACHEPREFIX="${PYTHONPYCACHEPREFIX:-${HOME}/.cache/pycache}" PYTHONDONTWRITEBYTECODE=1 python3 -B "${_repo_root}/.scripts/audit/all.py"; exit 0 ;;
		test) find "${_repo_root}" -name "*.sh" -not -path "*/.git/*" -exec sh -n {} +; _ui_ok "Todas as receitas POSIX estão válidas!"; exit 0 ;;
		--help|-h|help)
			_ui_banner "Universal Setup Orchestrator"
			_ui_info "Uso: $0 [receita[,receita2]] [--dry-run] [--profile=<receita>] [--host=<nome>]"
			_ui_info "Base: base, server, desktop"
			_ui_info "Derivadas: dev, icpc, contest, ai, agents, security, workspace, virtualization, host"
			_ui_info "Interno/Utilitários: shells, doctor, audit, test"
			exit 0 ;;
		*)
			if _validate_profile_spec "${_arg}"; then _profile="${_profile:+${_profile},}${_arg}"
			else _ui_err "Argumento desconhecido: ${_arg}"; exit 1; fi ;;
	esac
done

_run_recipe() {
	if [ -f "$1" ]; then
		_ui_sub "Executando: ${1#${_repo_root}/}"
		if [ "${_dry_run}" -eq 0 ]; then sh "$1"; fi
	else
		_ui_warn "Receita não encontrada: $1"
	fi
}

_ui_banner "Universal Setup Orchestrator"
_ui_info "Sistema detectado: ${DETECTED_OS} (${DETECTED_DISTRO} / ${DETECTED_DISTRO_FAMILY} | ${DETECTED_VIRT_ENV:-bare-metal}) | Raiz: ${_repo_root}"
[ "${_dry_run}" -eq 1 ] && _ui_warn "Modo DRY-RUN ativado (nenhuma receita será executada)."

if [ -z "${_profile}" ]; then
	_profile="$(_setup_prompt_recipe)" || exit 1
	if [ -z "${_profile}" ]; then _ui_info "Operação cancelada."; exit 0; fi
fi

_needs_checkpoint=0
_old_ifs="${IFS}"; IFS=','
for _p_chk in ${_profile}; do
	case "${_p_chk}" in base|desktop|freebsd-desktop|virtualization|host|server) _needs_checkpoint=1 ;; esac
done
IFS="${_old_ifs}"

if [ "${_dry_run}" -eq 0 ] && [ "${_needs_checkpoint}" -eq 1 ] && [ "${DETECTED_OS}" = "freebsd" ] && [ "${DETECTED_VIRT_ENV:-bare-metal}" = "bare-metal" ]; then
	if [ -f "${_repo_root}/freebsd/common/system/restore.sh" ]; then
		sh "${_repo_root}/freebsd/common/system/restore.sh" checkpoint agent || true
	fi
fi

### ================================
### PROFILE EXECUTION DISPATCH
### ================================
_exec_single_profile() {
	_cur_prof="$1"
	case "${_cur_prof}" in
		none|nenhuma) return 0 ;;
		base)
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" = "container" ]; then
				for _r in common/cli/python-runtime.sh common/cli/core.sh common/cli/shells.sh common/vcs/tools.sh; do _run_recipe "${_repo_root}/${_r}"; done
			else
				for _r in common/system/nopass.sh common/cli/python-runtime.sh common/cli/core.sh common/cli/shells.sh common/vcs/tools.sh common/fonts/fonts.sh; do _run_recipe "${_repo_root}/${_r}"; done
				case "${DETECTED_OS}" in
					freebsd)
						for _r in freebsd/common/system/sysctl.sh freebsd/desktop/system/system.sh freebsd/desktop/system/ttys.sh freebsd/desktop/system/zfs-arc.sh freebsd/desktop/devices/filesystem.sh; do _run_recipe "${_repo_root}/${_r}"; done ;;
					openbsd)
						for _r in openbsd/common/system/doas.sh openbsd/common/system/sysctl.sh; do _run_recipe "${_repo_root}/${_r}"; done ;;
					netbsd)
						for _r in netbsd/common/system/pkgin.sh netbsd/common/system/doas.sh netbsd/common/system/sysctl.sh; do _run_recipe "${_repo_root}/${_r}"; done ;;
					illumos) _run_recipe "${_repo_root}/illumos/server/base.sh" ;;
					macos)   _run_recipe "${_repo_root}/macos/bootstrap-brew.sh" ;;
					windows) [ "${DETECTED_DISTRO}" = "msys2" ] && { _run_recipe "${_repo_root}/windows/msys2/system.sh"; _run_recipe "${_repo_root}/windows/msys2/tools.sh"; } ;;
					linux)
						case "${DETECTED_DISTRO_FAMILY}" in
							debian) _run_recipe "${_repo_root}/linux/desktop/debian/system/base.sh" ;;
							arch)   _run_recipe "${_repo_root}/linux/desktop/arch/system/base.sh" ;;
							redhat) _run_recipe "${_repo_root}/linux/desktop/fedora/system/base.sh" ;;
							*)      _run_recipe "${_repo_root}/linux/common/system/console.sh" ;;
						esac ;;
				esac
			fi ;;
		fedora-desktop)  _run_recipe "${_repo_root}/linux/desktop/fedora/all.sh" ;;
		arch-desktop)    _run_recipe "${_repo_root}/linux/desktop/arch/all.sh" ;;
		debian-desktop)  _run_recipe "${_repo_root}/linux/desktop/debian/all.sh" ;;
		freebsd-desktop) _run_recipe "${_repo_root}/freebsd/desktop/all.sh" ;;
		openbsd-desktop) _run_recipe "${_repo_root}/openbsd/desktop/all.sh" ;;
		netbsd-desktop)  _run_recipe "${_repo_root}/netbsd/desktop/all.sh" ;;
		macos-desktop)   _run_recipe "${_repo_root}/macos/all.sh" ;;
		desktop)
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" = "container" ]; then
				_ui_warn "Perfil 'desktop' ignorado em container (use base, server ou dev)."; return 0
			fi
			case "${DETECTED_OS}" in
				freebsd) _run_recipe "${_repo_root}/freebsd/desktop/all.sh" ;;
				openbsd) _run_recipe "${_repo_root}/openbsd/desktop/all.sh" ;;
				netbsd)  _run_recipe "${_repo_root}/netbsd/desktop/all.sh" ;;
				macos)   _run_recipe "${_repo_root}/macos/all.sh" ;;
				linux)
					case "${DETECTED_DISTRO_FAMILY}" in
						debian) _run_recipe "${_repo_root}/linux/desktop/debian/all.sh" ;;
						arch)   _run_recipe "${_repo_root}/linux/desktop/arch/all.sh" ;;
						redhat) _run_recipe "${_repo_root}/linux/desktop/fedora/all.sh" ;;
						*)      _ui_warn "Família Linux '${DETECTED_DISTRO_FAMILY}' sem bundle desktop; use --profile=base." ;;
					esac ;;
				*) _ui_warn "Sistema '${DETECTED_OS}' sem bundle desktop." ;;
			esac ;;
		virtualization)
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" = "container" ]; then
				_ui_warn "Perfil 'virtualization' ignorado dentro de container."; return 0
			fi
			_run_recipe "${_repo_root}/common/cli/python-runtime.sh"
			if [ "${DETECTED_OS}" = "freebsd" ]; then
				for _r in freebsd/container/jails.sh freebsd/container/bastille.sh freebsd/container/bhyve.sh freebsd/container/podman.sh; do _run_recipe "${_repo_root}/${_r}"; done
			elif [ "${DETECTED_OS}" = "linux" ]; then
				[ "${DETECTED_DISTRO_FAMILY}" = "arch" ] && _run_recipe "${_repo_root}/linux/desktop/arch/virtualization/qemu.sh"
				_run_recipe "${_repo_root}/linux/container/incus.sh"; _run_recipe "${_repo_root}/linux/container/podman.sh"
			else _ui_warn "Perfil virtualization não se aplica diretamente a '${DETECTED_OS}'."; fi ;;
		dev|dev-host)
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" = "container" ] || [ "${SHELL_CONTEXT:-}" = "container" ]; then
				for _r in common/vcs/tools.sh common/languages/toolchain.sh common/languages/python.sh common/linters/ruff.sh; do _run_recipe "${_repo_root}/${_r}"; done
			else
				for _r in common/cli/multiplexers.sh common/vcs/tools.sh common/vcs/got.sh common/vcs/git-crypt.sh common/languages/toolchain.sh common/editors/install.sh common/languages/python.sh common/languages/java.sh common/languages/ruby.sh common/docs/typesetting.sh common/graphics/shaders.sh common/ai/ollama.sh common/linters/prettier.sh common/linters/ruff.sh common/linters/mermaid.sh; do _run_recipe "${_repo_root}/${_r}"; done
				if [ "${DETECTED_OS}" = "windows" ] && [ "${DETECTED_DISTRO}" = "msys2" ]; then
					for _r in windows/msys2/toolchains.sh windows/msys2/languages.sh windows/msys2/libraries.sh; do _run_recipe "${_repo_root}/${_r}"; done
				fi
			fi ;;
		shells)    _run_recipe "${_repo_root}/common/cli/python-runtime.sh"; _run_recipe "${_repo_root}/common/cli/shells.sh" ;;
		icpc)      _run_recipe "${_repo_root}/common/languages/icpc.sh" ;;
		contest)   _run_recipe "${_repo_root}/common/languages/contest.sh" ;;
		ai)        _run_recipe "${_repo_root}/common/ai/ollama.sh" ;;
		agents)    _run_recipe "${_repo_root}/common/ai/agents.sh" ;;
		security)
			_run_recipe "${_repo_root}/common/security/re.sh"
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" != "container" ]; then
				[ -f "${_repo_root}/common/security/wireshark.sh" ] && _run_recipe "${_repo_root}/common/security/wireshark.sh"
				[ "${DETECTED_OS}" = "linux" ] && _run_recipe "${_repo_root}/linux/common/security/firewall.sh"
			fi ;;
		workspace) _run_recipe "${_repo_root}/common/vcs/git-crypt.sh"; _run_recipe "${_repo_root}/common/vcs/workspace.sh" ;;
		host)
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" = "container" ]; then
				_ui_warn "Perfil 'host' ignorado dentro de container."; return 0
			fi
			_hid="${HOST_PROFILE:-$(hostname -s 2> "/dev/null" | tr '[:upper:]' '[:lower:]' || true)}"
			if [ -n "${_hid}" ] && [ -f "${_repo_root}/hosts/${_hid}.sh" ]; then _run_recipe "${_repo_root}/hosts/${_hid}.sh"
			elif [ -n "${_hid}" ] && [ -f "${_repo_root}/hosts/${_hid}-${DETECTED_OS}.sh" ]; then _run_recipe "${_repo_root}/hosts/${_hid}-${DETECTED_OS}.sh"
			else
				_available_hosts=""
				for _host_file in "${_repo_root}/hosts/"*.sh; do [ -f "${_host_file}" ] || continue; _available_hosts="${_available_hosts:+${_available_hosts} }${_host_file##*/}"; done
				_ui_warn "Perfil de hardware '${_hid:-desconhecido}' não encontrado em hosts/. Disponíveis: ${_available_hosts:-nenhum}"
				unset _available_hosts _host_file
			fi ;;
		server)
			if [ "${DETECTED_VIRT_ENV:-bare-metal}" = "container" ]; then
				for _r in common/cli/python-runtime.sh common/cli/core.sh common/cli/shells.sh common/vcs/tools.sh; do _run_recipe "${_repo_root}/${_r}"; done
				case "${DETECTED_OS}" in
					openbsd) _run_recipe "${_repo_root}/openbsd/server/base.sh" ;;
					netbsd)  _run_recipe "${_repo_root}/netbsd/server/base.sh" ;;
					illumos) _run_recipe "${_repo_root}/illumos/server/base.sh" ;;
				esac
			else
				for _r in common/system/persist.sh common/cli/python-runtime.sh common/cli/core.sh common/cli/shells.sh common/vcs/tools.sh; do _run_recipe "${_repo_root}/${_r}"; done
				case "${DETECTED_OS}" in
					freebsd) _run_recipe "${_repo_root}/freebsd/common/system/sysctl.sh" ;;
					openbsd) _run_recipe "${_repo_root}/openbsd/server/base.sh" ;;
					netbsd)  _run_recipe "${_repo_root}/netbsd/server/base.sh" ;;
					illumos) _run_recipe "${_repo_root}/illumos/server/base.sh" ;;
					linux)
						[ "${DETECTED_PKG_MGR}" = "apt" ] && _run_recipe "${_repo_root}/linux/server/ubuntu.sh"
						[ "${DETECTED_PKG_MGR}" = "apk" ] && _run_recipe "${_repo_root}/linux/server/alpine.sh"
						_run_recipe "${_repo_root}/linux/common/security/firewall.sh" ;;
				esac
			fi ;;
		doctor) sh "${_repo_root}/.scripts/audit/doctor.sh" ;;
		*) _ui_err "Perfil inválido: ${_cur_prof}"; exit 1 ;;
	esac
}

_old_ifs="${IFS}"; IFS=','
for _p_item in ${_profile}; do
	IFS="${_old_ifs}"
	[ -n "${_p_item}" ] || continue
	_exec_single_profile "${_p_item}"
done
IFS="${_old_ifs}"

_ui_ok "Processo concluído com sucesso!"
