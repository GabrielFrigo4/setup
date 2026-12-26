#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Cloud-Init NoCloud ISO Builder (lx, fb, ix)
# ----------------------------------------------------------------
set -eu

_vm_pack_iso() {
	_vm_py pack-iso "$1" "$2" "${3:-cidata}"
}

_vm_build_cidata_iso() {
	_vm_py cidata "$1" "$2" "$3" "$4" "$5" "$6" "${7:-}" "${8:-${VM_SERVER:-0}}" "${9:-${VM_DISTRO:-}}"
}

_vm_provision_netbsd_offline() {
	_nb_img="$1"; _nb_user="${2:-netbsd}"; _nb_key="${3:-}"; _nb_ip="${4:-}"; _nb_gw="${5:-}"
	command -v mdconfig > "/dev/null" 2>&1 || return 1
	_nb_md="$(${ELEVATE} mdconfig -a -t vnode -f "${_nb_img}" 2> "/dev/null" || true)"
	[ -n "${_nb_md}" ] || return 1
	${ELEVATE} gpart recover "${_nb_md}" > "/dev/null" 2>&1 || true
	_nb_mnt="$(_vm_mktemp_dir)" || return 1
	_nb_ok=0; _nb_err=""
	trap 'rm -rf "${_nb_mnt}" "${_nb_mnt}.err" 2> "/dev/null" || true' EXIT INT TERM
	for _nb_part in /dev/"${_nb_md}"p* /dev/"${_nb_md}"s* "/dev/${_nb_md}"; do
		[ -e "${_nb_part}" ] || continue
		if ${ELEVATE} mount -t ufs "${_nb_part}" "${_nb_mnt}" 2> "${_nb_mnt}.err" || ${ELEVATE} mount -t ufs -o noclusterr "${_nb_part}" "${_nb_mnt}" 2>> "${_nb_mnt}.err"; then
			if [ -f "${_nb_mnt}/boot.cfg" ]; then
				${ELEVATE} sed -i '' -e '/^consdev=/d' -e 's/^timeout=.*/timeout=1/' "${_nb_mnt}/boot.cfg" 2> "/dev/null" || true
				printf 'consdev=com0,115200\n' | ${ELEVATE} tee -a "${_nb_mnt}/boot.cfg" > "/dev/null"
			fi
			if [ -n "${_nb_key}" ] && [ -d "${_nb_mnt}/etc" ]; then
				{
					printf 'sshd=YES\n'
					if [ -n "${_nb_ip}" ] && [ -n "${_nb_gw}" ]; then
						printf 'ifconfig_vioif0="inet %s netmask 255.255.255.0"\n' "${_nb_ip}"
						printf 'defaultroute="%s"\n' "${_nb_gw}"
						printf 'dhcpcd=NO\n'
					else
						printf 'dhcpcd=YES\n'
					fi
				} | ${ELEVATE} tee -a "${_nb_mnt}/etc/rc.conf" > "/dev/null"
				printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' | ${ELEVATE} tee "${_nb_mnt}/etc/resolv.conf" > "/dev/null"
				printf 'PermitRootLogin prohibit-password\nAcceptEnv HOST_OS LC_RAW_TTY\n' | ${ELEVATE} tee -a "${_nb_mnt}/etc/ssh/sshd_config" > "/dev/null"
				${ELEVATE} mkdir -p "${_nb_mnt}/root/.ssh" && ${ELEVATE} chmod 0700 "${_nb_mnt}/root/.ssh"
				printf '%s\n' "${_nb_key}" | ${ELEVATE} tee "${_nb_mnt}/root/.ssh/authorized_keys" > "/dev/null"
				${ELEVATE} chmod 0600 "${_nb_mnt}/root/.ssh/authorized_keys"
				${ELEVATE} touch "${_nb_mnt}/etc/.vm-firstboot"
				cat <<- RCEOF | ${ELEVATE} tee -a "${_nb_mnt}/etc/rc.local" > "/dev/null"
					if [ -f /etc/.vm-firstboot ]; then
						id "${_nb_user}" > "/dev/null" 2>&1 || useradd -m -G wheel -s /bin/sh "${_nb_user}"
						mkdir -p "/home/${_nb_user}/.ssh" && chmod 0700 "/home/${_nb_user}/.ssh"
						cp /root/.ssh/authorized_keys "/home/${_nb_user}/.ssh/authorized_keys"
						chown -R "${_nb_user}:users" "/home/${_nb_user}/.ssh" 2> "/dev/null" || chown -R "${_nb_user}:wheel" "/home/${_nb_user}/.ssh"
						chmod 0600 "/home/${_nb_user}/.ssh/authorized_keys"
						rm -f /etc/.vm-firstboot
					fi
				RCEOF
				_nb_ok=1
			fi
			${ELEVATE} umount "${_nb_mnt}" > "/dev/null" 2>&1 || true
		else
			_nb_err="${_nb_err}${_nb_part}: $(tr '\n' ' ' < "${_nb_mnt}.err" 2> "/dev/null" || true) | "
		fi
		rm -f "${_nb_mnt}.err" 2> "/dev/null" || true
	done
	${ELEVATE} mdconfig -d -u "${_nb_md}" > "/dev/null" 2>&1 || true
	rmdir "${_nb_mnt}" 2> "/dev/null" || true
	[ "${_nb_ok}" -eq 1 ]
}

_vm_patch_netbsd_serial() {
	_vm_provision_netbsd_offline "$1" || true
}
