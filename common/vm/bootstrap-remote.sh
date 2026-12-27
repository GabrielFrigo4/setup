#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helper: Remote Guest Package, Share, Repo & Editor Provisioner
# ----------------------------------------------------------------

_vm_bootstrap_remote() {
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
}
