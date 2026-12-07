#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Unified Remote Guest Environment Bootstrapper
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"

_guest_id="${1:-}"
_vm_user="${2:-}"
_vm_ip="${3:-}"
[ "$#" -ge 3 ] && shift 3 || { _ui_err "Uso: bootstrap.sh <lx|fb|ob|nb> <usuario> <ip> [--port P] [--nfs] [--no-nfs] [--vault]"; exit 1; }

_ssh_port=22
_host_os="$(uname -s 2> "/dev/null" || echo "unknown")"
_host_user="${HOST_USER:-${USER:-$(id -un)}}"
_host_home="${HOST_HOME:-${HOME:-}}"
_nfs_ip="${NFS_HOST_IP:-${LINUX_HOST_GATEWAY:-192.168.8.1}}"
_use_share=0
case "${_host_os}" in
	FreeBSD|Linux) _use_share=1 ;;
esac
_use_vault=0

while [ "$#" -gt 0 ]; do
	case "$1" in
		--port|-p)          [ "$#" -ge 2 ] || exit 1; _ssh_port="$2"; shift 2 ;;
		--nfs|--share)      _use_share=1; shift ;;
		--no-nfs|--no-share) _use_share=0; shift ;;
		--vault)            _use_vault=1; shift ;;
		*)                  shift ;;
	esac
done

_ssh_base="ssh -p ${_ssh_port} -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new"
[ "${_use_vault}" -eq 1 ] && _ssh_base="${_ssh_base} -A"

_ui_step "Aguardando SSH em ${_vm_user}@${_vm_ip}:${_ssh_port}..."
_w=0
while [ "${_w}" -lt 45 ]; do
	if ssh -p "${_ssh_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_vm_user}@${_vm_ip}" true > "/dev/null" 2>&1; then
		break
	fi
	sleep 2; _w=$((_w + 1))
done

if [ "${_guest_id}" = "lx" ]; then
	${_ssh_base} "${_vm_user}@${_vm_ip}" "command -v cloud-init > '/dev/null' 2>&1 && cloud-init status --wait > '/dev/null' 2>&1 || true"
fi

if [ "${_guest_id}" = "lx" ] && [ "${_host_os}" = "FreeBSD" ] && [ "${_use_share}" -eq 1 ]; then
	_ui_step "Aplicando espelhamento NFS + UID 1001 no guest Debian..."
	_bhyve_guest="${_setup_root}/linux/desktop/debian/bhyve-guest.sh"
	if [ -f "${_bhyve_guest}" ]; then
		${_ssh_base} "${_vm_user}@${_vm_ip}" "mkdir -p /tmp/setup-boot/core /tmp/setup-boot/common/languages /tmp/setup-boot/linux/desktop/debian"
		scp -P "${_ssh_port}" -q "${_setup_root}/core/ui.sh" "${_setup_root}/core/elevate.sh" "${_vm_user}@${_vm_ip}:/tmp/setup-boot/core/"
		scp -P "${_ssh_port}" -q "${_setup_root}/common/languages/java.sh" "${_vm_user}@${_vm_ip}:/tmp/setup-boot/common/languages/"
		scp -P "${_ssh_port}" -q "${_bhyve_guest}" "${_vm_user}@${_vm_ip}:/tmp/setup-boot/linux/desktop/debian/bhyve-guest.sh"
		${_ssh_base} -t "${_vm_user}@${_vm_ip}" "trap 'rm -rf /tmp/setup-boot' EXIT INT TERM; HOST_USER='${_host_user}' HOST_HOME='${_host_home}' NFS_HOST_IP='${_nfs_ip}' sh /tmp/setup-boot/linux/desktop/debian/bhyve-guest.sh"
		_ui_ok "Guest Debian integrado via NFS com o host FreeBSD!"
	fi
fi

_ui_step "Provisionando Environment (Setup, Shell, Profile) e acesso ao host em ${_vm_user}@${_vm_ip}..."
${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -s -- "${_guest_id}" "${_use_vault}" "${_host_os}" "${_use_share}" "${_host_home}" "${_nfs_ip}" << 'EOF'
set -eu
_gid="$1"
_vault="$2"
_hos="$3"
_share="$4"
_hhome="$5"
_nip="$6"
if [ "$(id -u)" -ne 0 ]; then
	if command -v doas > "/dev/null" 2>&1; then _elev="doas"; elif command -v sudo > "/dev/null" 2>&1; then _elev="sudo"; else _elev=""; fi
else
	_elev=""
fi
case "${_gid}" in
	lx) ${_elev} apt-get update && ${_elev} apt-get install -y git curl zsh ;;
	fb) ${_elev} env ASSUME_ALWAYS_YES=yes pkg bootstrap -f || true; ${_elev} pkg install -y git curl zsh ;;
	ob) ${_elev} pkg_add -I git curl zsh || true ;;
	nb) ${_elev} pkgin -y update && ${_elev} pkgin -y install git curl zsh || true ;;
esac
if [ "${_share}" -eq 1 ] && [ -n "${_hhome}" ] && [ "${_hhome}" != "/root" ] && [ "${_hhome}" != "${HOME:-}" ]; then
	${_elev} mkdir -p "${_hhome}" 2> "/dev/null" || true
	if [ "${_hos}" = "FreeBSD" ]; then
		case "${_gid}" in
			fb)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "${_nip}:${_hhome} ${_hhome} nfs rw,soft,intr,nfsv3,bg 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount_nfs -o nfsv3,rw,soft,intr "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || true
				;;
			ob)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "${_nip}:${_hhome} ${_hhome} nfs rw,soft,intr,-3,bg 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount -t nfs -o rw,soft,intr,-3 "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || true
				;;
			nb)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "${_nip}:${_hhome} ${_hhome} nfs rw,soft,intr,-3,bg 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount_nfs -3 -o rw,soft,intr "${_nip}:${_hhome}" "${_hhome}" > "/dev/null" 2>&1 || true
				;;
		esac
	elif [ "${_hos}" = "Linux" ]; then
		case "${_gid}" in
			lx)
				grep -q "${_hhome}" /etc/fstab 2> "/dev/null" || echo "hosthome ${_hhome} 9p trans=virtio,version=9p2000.L,rw,nofail 0 0" | ${_elev} tee -a /etc/fstab > "/dev/null"
				${_elev} mount -t 9p -o trans=virtio,version=9p2000.L,rw hosthome "${_hhome}" > "/dev/null" 2>&1 || true
				;;
			fb)
				${_elev} kldload virtio_p9fs > "/dev/null" 2>&1 || true
				${_elev} mount -t p9fs hosthome "${_hhome}" > "/dev/null" 2>&1 || true
				;;
		esac
	fi
fi
mkdir -p "${HOME}/.local/share"
for _repo in setup shell profile; do
	_dst="${HOME}/.local/share/${_repo}"
	[ -d "${_dst}/.git" ] && git -C "${_dst}" pull --ff-only || git clone "https://github.com/GabrielFrigo4/${_repo}.git" "${_dst}"
done
if [ "${_vault}" -eq 1 ]; then
	_vdst="${HOME}/.local/share/vault"
	[ -d "${_vdst}/.git" ] || git clone "git@github.com:GabrielFrigo4/vault.git" "${_vdst}" || true
fi
SHELL_CONTEXT=server sh "${HOME}/.local/share/shell/install.sh" || true
[ -f "${HOME}/.local/share/profile/profile.sh" ] && sh "${HOME}/.local/share/profile/profile.sh" sync || true
case "${_gid}" in
	lx) ${_elev} apt-get autoremove -y > "/dev/null" 2>&1 || true; ${_elev} apt-get clean > "/dev/null" 2>&1 || true; ${_elev} rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/* > "/dev/null" 2>&1 || true; ${_elev} rm -rf /var/lib/apt/lists/* > "/dev/null" 2>&1 || true ;;
	fb) ${_elev} pkg clean -ay > "/dev/null" 2>&1 || true ;;
	nb) ${_elev} pkgin -y clean > "/dev/null" 2>&1 || true ;;
esac
EOF

_ui_ok "Environment provisionado com sucesso na VM (${_guest_id})!"
