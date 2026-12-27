#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Unified Remote Guest Environment Bootstrapper
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/profile.sh"
. "${_setup_root}/common/vm/bootstrap-desktop.sh"
. "${_setup_root}/common/vm/bootstrap-elev.sh"
. "${_setup_root}/common/vm/bootstrap-agents.sh"

[ "$#" -ge 3 ] || { _ui_err "Uso: bootstrap.sh <lx|fb|ob|nb|ix|wn|mx> <usuario> <ip> [--port P] [--elevation-only] [--shell|--no-shell] [--setup[=R]|--no-setup] [--profile|--no-profile] [--editors[=L]|--no-editors] [--vault] [--none] [--with L] [--share|--share-ro|--no-share]"; exit 1; }
_guest_id="$1"; _vm_user="$2"; _vm_ip="$3"; shift 3

_ssh_port=22
_elevation_only=0
_srv_elev_active=0
_host_os="$(uname -s 2> "/dev/null" || echo "unknown")"; _host_user="${HOST_USER:-${USER:-$(id -un)}}"
_host_home="${HOST_HOME:-${HOME:-}}"; _nfs_ip="${NFS_HOST_IP:-${LINUX_HOST_GATEWAY:-192.168.8.1}}"
_prov_reset

while [ "$#" -gt 0 ]; do
	case "$1" in
		--port|-p) [ "$#" -ge 2 ] || exit 1; _ssh_port="$2"; shift 2 ;;
		--elevation-only) _elevation_only=1; shift ;;
		*)
			if _prov_consume_flag "$@"; then
				[ "$#" -ge "${_prov_shift}" ] && shift "${_prov_shift}"
			else
				shift
			fi
			;;
	esac
done

_use_vault="${_prov_vault}"
_use_share=0
_share_mode="${_prov_share_mode:-rw}"
[ -n "${_prov_share_dir:-}" ] && _host_home="${_prov_share_dir}"
if [ "${_prov_share}" -ge 0 ]; then
	_use_share="${_prov_share}"
elif [ "${_host_os}" = "FreeBSD" ] || [ "${_host_os}" = "Linux" ] || [ "${_host_os}" = "SunOS" ]; then
	[ "${_prov_profile}" -eq 1 ] || [ "${_prov_setup_clone}" -eq 1 ] && _use_share=1 || true
fi
if [ "${_use_share}" -eq 1 ]; then
	_host_home="$(_vm_validate_share_dir "${_host_home}" "${_share_mode}")" || exit 1
fi

_is_server=0
case ",${_prov_setup_run:-}," in *,server,*) _is_server=1 ;; esac
if [ "${VM_SERVER:-0}" = "1" ] || [ "${VM_NOPASS:-1}" = "0" ]; then
	_is_server=1
fi
_doas_mode_word="nopass"
[ "${_is_server}" -eq 1 ] && _doas_mode_word="persist"

if [ "${_elevation_only}" -eq 0 ] && [ "${_prov_shell}" -eq 0 ] && [ "${_prov_profile}" -eq 0 ] && [ "${_prov_setup_clone}" -eq 0 ] && [ -z "${_prov_editors:-}" ] && [ -z "${_prov_agents:-}" ] && [ "${_use_vault}" -eq 0 ] && [ "${_use_share}" -eq 0 ]; then
	_ui_info "Nenhuma camada selecionada para ${_guest_id}."
	exit 0
fi

_ssh_bin="$(_vm_ssh_bin)"
_ssh_null="/dev/null"
case "${_ssh_bin}" in *.exe|*.EXE) _ssh_null="NUL" ;; esac
_ssh_id_opt="$(_vm_ssh_id_opt)"
export MSYS2_ARG_CONV_EXCL="*"
_ssh_base="${_ssh_bin} -x -p ${_ssh_port}"
if [ -n "${_ssh_id_opt}" ]; then
	_ssh_base="${_ssh_base} ${_ssh_id_opt}"
fi
_ssh_base="${_ssh_base} -o ForwardX11=no -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=${_ssh_null} -o GlobalKnownHostsFile=${_ssh_null} -o LogLevel=ERROR"
[ "${_use_vault}" -eq 1 ] && _ssh_base="${_ssh_base} -A"
_ssh_tty=""; [ -t 0 ] && [ -t 1 ] && _ssh_tty="-t"
[ "${_guest_id}" = "wn" ] && { _bootstrap_windows; exit $?; }

_ui_step "Aguardando SSH em ${_vm_user}@${_vm_ip}:${_ssh_port}..."
_w=0; _ssh_ok=0
while [ "${_w}" -lt 45 ]; do
	${_ssh_base} -o ConnectTimeout=2 "${_vm_user}@${_vm_ip}" true > "/dev/null" 2>&1 && { _ssh_ok=1; break; }
	sleep 2; _w=$((_w + 1))
done
if [ "${_ssh_ok}" -eq 0 ]; then
	[ "${_guest_id}" = "mx" ] && { _ui_warn "SSH ainda indisponível na VM macOS (${_vm_ip}). Conclua o Assistente via 'mx console', ative Login Remoto e rode 'mx bootstrap'."; exit 0; }
	_ui_err "SSH não respondeu em ${_vm_user}@${_vm_ip}:${_ssh_port}."; exit 1
fi

if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
	${_ssh_base} -n "${_vm_user}@${_vm_ip}" "command -v cloud-init > '/dev/null' 2>&1 && cloud-init status --wait > '/dev/null' 2>&1 || true" || true
	_rw=0; while [ "${_rw}" -lt 8 ] && ! ${_ssh_base} -n -o ConnectTimeout=2 "${_vm_user}@${_vm_ip}" true > "/dev/null" 2>&1; do sleep 2; _rw=$((_rw + 1)); done
	[ "${_elevation_only}" -eq 0 ] && _vm_server_elev_enable || true
fi

if [ "${_elevation_only}" -eq 1 ]; then
	_vm_bootstrap_bsd_doas
	_ui_ok "Elevação nativa (sudo/doas, ${_doas_mode_word}) configurada na VM (${_guest_id})."
	exit 0
fi

if [ "${_guest_id}" = "lx" ] && [ "${_host_os}" = "FreeBSD" ] && [ "${_use_share}" -eq 1 ] && ${_ssh_base} "${_vm_user}@${_vm_ip}" "test -f /etc/debian_version" 2> "/dev/null"; then
	_ui_step "Aplicando espelhamento NFS + UID 1001 no guest Debian..."
	_bhyve_guest="${_setup_root}/linux/desktop/debian/bhyve-guest.sh"
	if [ -f "${_bhyve_guest}" ]; then
		${_ssh_base} "${_vm_user}@${_vm_ip}" "mkdir -p /tmp/setup-boot/core /tmp/setup-boot/common/languages /tmp/setup-boot/linux/desktop/debian"
		scp -P "${_ssh_port}" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR -q "${_setup_root}/core/ui.sh" "${_setup_root}/core/elevate.sh" "${_vm_user}@${_vm_ip}:/tmp/setup-boot/core/"
		scp -P "${_ssh_port}" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR -q "${_setup_root}/common/languages/java.sh" "${_vm_user}@${_vm_ip}:/tmp/setup-boot/common/languages/"
		scp -P "${_ssh_port}" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR -q "${_bhyve_guest}" "${_vm_user}@${_vm_ip}:/tmp/setup-boot/linux/desktop/debian/bhyve-guest.sh"
		# shellcheck disable=SC2086
		_q_u="$(printf '%s' "${_host_user}" | sed "s/'/'\\\\''/g")"; _q_h="$(printf '%s' "${_host_home}" | sed "s/'/'\\\\''/g")"; _q_n="$(printf '%s' "${_nfs_ip}" | sed "s/'/'\\\\''/g")"
		${_ssh_base} ${_ssh_tty} "${_vm_user}@${_vm_ip}" "trap 'rm -rf /tmp/setup-boot' EXIT INT TERM; HOST_USER='${_q_u}' HOST_HOME='${_q_h}' NFS_HOST_IP='${_q_n}' sh /tmp/setup-boot/linux/desktop/debian/bhyve-guest.sh"
		_ui_ok "Guest Debian integrado via NFS com o host FreeBSD!"
	fi
fi
if ! _vm_bootstrap_bsd_doas; then
	case "${_guest_id}" in
		lx|ob) _ui_warn "Paridade sudo/doas via root não concluída em ${_vm_ip}; prosseguindo com elevação atual." ;;
		*) exit 1 ;;
	esac
fi

_vm_server_elev_enable || true

_ui_step "Provisionando ($(_prov_layers_str 1)) em ${_vm_user}@${_vm_ip}..."
_setup_run_arg="${_prov_setup_run:-none}"
_editors_arg="${_prov_editors:-none}"
${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -s -- "${_guest_id}" "${_prov_shell}" "${_prov_profile}" "${_prov_setup_clone}" "${_setup_run_arg}" "${_use_vault}" "${_host_os}" "${_use_share}" "${_host_home}" "${_nfs_ip}" "${_share_mode}" "${_editors_arg}" << 'EOF'
set -eu
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_gid="$1"; _p_sh="$2"; _p_pr="$3"; _p_sc="$4"; _p_sr="$5"; _vault="$6"; _hos="$7"; _share="$8"; _hhome="$9"
shift 9; _nip="${1:-192.168.8.1}"; _smode="${2:-rw}"; _p_ed="${3:-none}"
_elev=""
if [ "$(id -u)" -ne 0 ]; then
	if command -v doas > "/dev/null" 2>&1 && { [ -f "/etc/doas.conf" ] || [ -f "/usr/local/etc/doas.conf" ] || [ -f "/usr/pkg/etc/doas.conf" ]; }; then _elev="doas"; elif command -v pfexec > "/dev/null" 2>&1; then _elev="pfexec"; elif command -v sudo > "/dev/null" 2>&1; then _elev="sudo"; elif command -v doas > "/dev/null" 2>&1; then _elev="doas"; fi
fi
_pkgs=""
[ "${_p_sh}" -eq 1 ] || [ "${_p_pr}" -eq 1 ] || [ "${_p_sc}" -eq 1 ] || [ "${_vault}" -eq 1 ] && _pkgs="git"
if { [ "${_p_sh}" -eq 1 ] || [ "${_p_pr}" -eq 1 ] || [ "${_p_sc}" -eq 1 ]; } && ! command -v curl > "/dev/null" 2>&1; then _pkgs="${_pkgs:+${_pkgs} }curl"; fi
[ "${_vault}" -eq 1 ] && _pkgs="${_pkgs:+${_pkgs} }git-crypt"
if [ -n "${_pkgs}" ]; then
	case "${_gid}" in
		lx) if command -v dnf > "/dev/null" 2>&1; then ${_elev} dnf -y upgrade && ${_elev} dnf -y install ${_pkgs}; elif command -v apk > "/dev/null" 2>&1; then ${_elev} apk update && (${_elev} apk upgrade --available || true) && ${_elev} apk add --no-cache ${_pkgs}; elif command -v pacman > "/dev/null" 2>&1; then ${_elev} pacman -Syu --noconfirm --needed ${_pkgs}; else ${_elev} apt-get update -qq && ${_elev} env DEBIAN_FRONTEND=noninteractive apt-get install -y ${_pkgs}; fi ;;
		fb)
			_fb_p=""; for _x in ${_pkgs}; do case "${_x}" in git) _fb_p="${_fb_p} devel/git" ;; curl) _fb_p="${_fb_p} ftp/curl" ;; git-crypt) _fb_p="${_fb_p} security/git-crypt" ;; *) _fb_p="${_fb_p} ${_x}" ;; esac; done
			_pw=0; while pgrep -x pkg > "/dev/null" 2>&1 && [ "${_pw}" -lt 30 ]; do sleep 2; _pw=$((_pw + 1)); done
			pkg -N > "/dev/null" 2>&1 || ${_elev} env ASSUME_ALWAYS_YES=yes pkg bootstrap -f || true
			${_elev} env ASSUME_ALWAYS_YES=yes pkg update || true; ${_elev} env ASSUME_ALWAYS_YES=yes pkg install -y ${_fb_p} || { sleep 4; ${_elev} env ASSUME_ALWAYS_YES=yes pkg install -y ${_fb_p}; } ;;
		ob) ${_elev} pkg_add -I ${_pkgs} || true ;;
		nb)
			if command -v pkgin > "/dev/null" 2>&1; then
				${_elev} pkgin -y update && ${_elev} pkgin -y upgrade || true
				${_elev} pkgin -y install ${_pkgs} || true
			else
				_nb_ver="$(uname -r | cut -d_ -f1)"; _nb_arch="$(uname -m)"
				_pkg_p="https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All"
				${_elev} env PKG_PATH="${_pkg_p}" pkg_add ${_pkgs} || true
			fi
			;;
		ix) ${_elev} pkg install ${_pkgs} || true ;;
		mx) command -v brew > "/dev/null" 2>&1 && brew install ${_pkgs} || true ;;
	esac
fi
if [ "${_share}" -eq 1 ] && [ -n "${_hhome}" ] && [ "${_hhome}" != "/root" ] && [ "${_hhome}" != "${HOME:-}" ]; then
	${_elev} mkdir -p "${_hhome}" 2> "/dev/null" || true
	if [ "${_hos}" = "FreeBSD" ] || [ "${_hos}" = "SunOS" ]; then
		case "${_gid}" in
			fb)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "${_nip}:${_hhome} ${_hhome} nfs ${_smode},soft,intr,nolockd,nfsv3,bg 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount_nfs -o nfsv3,${_smode},soft,intr,nolockd "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || echo "WARN: falha mount_nfs ${_nip}:${_hhome}" >&2
				;;
			ob)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "${_nip}:${_hhome} ${_hhome} nfs ${_smode},soft,intr,-3,bg 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount -t nfs -o ${_smode},soft,intr,-3 "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || echo "WARN: falha mount nfs ${_nip}:${_hhome}" >&2
				;;
			nb)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "${_nip}:${_hhome} ${_hhome} nfs ${_smode},soft,intr,-3,bg 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount_nfs -3 -o ${_smode},soft,intr "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || echo "WARN: falha mount_nfs ${_nip}:${_hhome}" >&2
				;;
			ix)
				${_elev} mount -F nfs -o vers=3,${_smode},soft,intr "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || echo "WARN: falha mount nfs ${_nip}:${_hhome}" >&2
				;;
		esac
	elif [ "${_hos}" = "Linux" ]; then
		case "${_gid}" in
			lx)
				if ${_elev} mount -t virtiofs -o "${_smode}" hosthome "${_hhome}" > "/dev/null" 2>&1; then
					grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "hosthome ${_hhome} virtiofs ${_smode},nofail 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				else
					grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "hosthome ${_hhome} 9p trans=virtio,version=9p2000.L,${_smode},nofail 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
					${_elev} mount -t 9p -o trans=virtio,version=9p2000.L,${_smode} hosthome "${_hhome}" > "/dev/null" 2>&1 || true
				fi
				;;
			fb)
				${_elev} kldload virtio_p9fs > "/dev/null" 2>&1 || true
				${_elev} mount -t p9fs -o ${_smode} hosthome "${_hhome}" > "/dev/null" 2>&1 || true
				;;
		esac
	fi
fi
_repos=""
[ "${_p_sc}" -eq 1 ] && _repos="${_repos} setup"
[ "${_p_sh}" -eq 1 ] && _repos="${_repos} shell"
[ "${_p_pr}" -eq 1 ] && _repos="${_repos} profile"
if [ -n "${_repos}" ] || [ "${_vault}" -eq 1 ]; then
	mkdir -p "${HOME}/.local/share"
	for _repo in ${_repos}; do
		_dst="${HOME}/.local/share/${_repo}"
		[ -d "${_dst}/.git" ] && git -C "${_dst}" pull --ff-only || git clone "https://github.com/GabrielFrigo4/${_repo}.git" "${_dst}"
	done
fi
if [ "${_vault}" -eq 1 ]; then
	_vdst="${HOME}/.local/share/vault"
	[ -d "${_vdst}/.git" ] || git clone "git@github.com:GabrielFrigo4/vault.git" "${_vdst}" || true
fi
_stp_dir=""; [ -f "/usr/local/share/setup/setup.sh" ] && _stp_dir="/usr/local/share/setup" || { [ -f "${HOME}/.local/share/setup/setup.sh" ] && _stp_dir="${HOME}/.local/share/setup"; }
_vm_sh_ctx="server"
case ",${_p_sr}," in *,desktop,*) _vm_sh_ctx="desktop" ;; esac
if [ "${_p_sh}" -eq 1 ]; then
	if [ -n "${_stp_dir}" ]; then sh "${_stp_dir}/setup.sh" shells || echo "WARN: setup.sh shells retornou erro" >&2
	else _tmp_setup="$(mktemp -d)"; git clone --depth 1 "https://github.com/GabrielFrigo4/setup.git" "${_tmp_setup}" && sh "${_tmp_setup}/setup.sh" shells || true; rm -rf "${_tmp_setup}"; fi
	SHELL_CONTEXT="${_vm_sh_ctx}" sh "${HOME}/.local/share/shell/install.sh" || echo "WARN: shell/install.sh retornou erro" >&2
fi
if [ -n "${_p_sr}" ] && [ "${_p_sr}" != "none" ] && [ -n "${_stp_dir}" ]; then
	sh "${_stp_dir}/setup.sh" "${_p_sr}"
fi
if [ "${_p_pr}" -eq 1 ] && [ -f "${HOME}/.local/share/profile/profile.sh" ]; then _pr_f=""; [ "${_vm_sh_ctx}" != "desktop" ] && _pr_f="--headless"; sh "${HOME}/.local/share/profile/profile.sh" sync ${_pr_f} || echo "WARN: profile.sh sync retornou erro" >&2; fi
if [ -n "${_pkgs}" ]; then
	case "${_gid}" in
		lx) if command -v dnf > "/dev/null" 2>&1; then ${_elev} dnf -y autoremove > "/dev/null" 2>&1 || true; ${_elev} dnf clean all > "/dev/null" 2>&1 || true; elif command -v apk > "/dev/null" 2>&1; then true; elif command -v pacman > "/dev/null" 2>&1; then ${_elev} pacman -Sc --noconfirm > "/dev/null" 2>&1 || true; else ${_elev} apt-get autoremove -y > "/dev/null" 2>&1 || true; ${_elev} apt-get clean > "/dev/null" 2>&1 || true; ${_elev} rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/* > "/dev/null" 2>&1 || true; fi ;;
		fb) ${_elev} pkg clean -ay > "/dev/null" 2>&1 || true ;;
		nb) ${_elev} pkgin -y clean > "/dev/null" 2>&1 || true ;;
	esac
fi
EOF

if [ "${_use_vault}" -eq 1 ]; then
	_vkey="$(_vm_find_vault_key || true)"
	if [ -n "${_vkey}" ]; then
		_ui_sub "Transferindo vault.key (0700/0600) e destravando Vault com git-crypt..."
		${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -c 'set -eu; umask 077; mkdir -p "${HOME}/.config/vault"; chmod 0700 "${HOME}/.config/vault"; cat > "${HOME}/.config/vault/vault.key"; chmod 0600 "${HOME}/.config/vault/vault.key"; if [ -d "${HOME}/.local/share/vault/.git" ] && command -v git-crypt > "/dev/null" 2>&1; then (cd "${HOME}/.local/share/vault" && git-crypt unlock "${HOME}/.config/vault/vault.key") > "/dev/null" 2>&1 || true; fi' < "${_vkey}"
	fi
fi

if [ -n "${_editors_arg}" ] && [ "${_editors_arg}" != "none" ]; then
	${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -s -- "${_editors_arg}" << 'EDEOF'
set -eu
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_p_ed="$1"
_stp_dir=""; [ -f "/usr/local/share/setup/setup.sh" ] && _stp_dir="/usr/local/share/setup" || { [ -f "${HOME}/.local/share/setup/setup.sh" ] && _stp_dir="${HOME}/.local/share/setup"; }
[ -n "${_stp_dir}" ] && [ -f "${_stp_dir}/common/editors/install.sh" ] && sh "${_stp_dir}/common/editors/install.sh" "${_p_ed}" || true
for _ed in "emacs:${HOME}/.emacs.d:emacs" "helix:${HOME}/.config/helix:helix" "neovim:${HOME}/.config/nvim:neovim" "vim:${HOME}/.vim:vim"; do
	_ek="${_ed%%:*}"; _er="${_ed#*:}"; _edst="${_er%%:*}"; _erep="${_er##*:}"
	case ",${_p_ed}," in *,all,*|*,"${_ek}",*) [ -d "${_edst}/.git" ] || { mkdir -p "$(dirname "${_edst}")"; git clone --depth 1 "https://github.com/GabrielFrigo4/${_erep}.git" "${_edst}" || true; } ;; esac
done
[ -f "${HOME}/.vim/vimrc" ] && [ ! -e "${HOME}/.vimrc" ] && ln -sf "${HOME}/.vim/vimrc" "${HOME}/.vimrc" || true
EDEOF
fi

[ -n "${_prov_agents:-}" ] && _vm_bootstrap_agents "${_prov_agents}" || true
_vm_server_elev_cleanup
_ui_ok "Environment provisionado com sucesso na VM (${_guest_id})!"
