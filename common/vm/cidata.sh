#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Cloud-Init NoCloud ISO Builder (lx, fb, il)
# ----------------------------------------------------------------
set -eu

_vm_pack_iso() {
	_src_dir="$1"
	_out_iso="$2"
	_label="${3:-cidata}"
	if command -v xorriso > "/dev/null" 2>&1; then
		xorriso -as genisoimage -output "${_out_iso}" -volid "${_label}" -joliet -rock "${_src_dir}" > "/dev/null" 2>&1
	elif command -v genisoimage > "/dev/null" 2>&1; then
		genisoimage -output "${_out_iso}" -volid "${_label}" -joliet -rock "${_src_dir}" > "/dev/null" 2>&1
	elif command -v mkisofs > "/dev/null" 2>&1; then
		mkisofs -output "${_out_iso}" -volid "${_label}" -joliet -rock "${_src_dir}" > "/dev/null" 2>&1
	elif command -v makefs > "/dev/null" 2>&1; then
		makefs -t cd9660 -o "rockridge,label=${_label}" "${_out_iso}" "${_src_dir}" > "/dev/null" 2>&1
	elif command -v hdiutil > "/dev/null" 2>&1; then
		hdiutil makehybrid -o "${_out_iso}" -hfs -joliet -iso -default-volume-name "${_label}" "${_src_dir}" > "/dev/null" 2>&1
	else
		return 1
	fi
}

_vm_build_cidata_iso() {
	_guest_id="$1"
	_vm_name="$2"
	_vm_user="$3"
	_vm_ip="$4"
	_gw_ip="$5"
	_out_iso="$6"
	_vm_mac="${7:-}"
	_pubkey="$(_vm_find_ssh_pubkey || true)"
	[ -n "${_pubkey}" ] || { _ui_err "Nenhuma chave pública SSH (~/.ssh/id_*.pub) encontrada."; return 1; }

	_tmp_dir="$(mktemp -d)"
	trap 'rm -rf "${_tmp_dir}"' EXIT INT TERM
	cat <<- EOF >| "${_tmp_dir}/meta-data"
		instance-id: ${_vm_name}-$(date +%s 2> "/dev/null" || echo 1)
		local-hostname: ${_vm_name}
	EOF

	_uid_line=""
	[ "${_guest_id}" = "lx" ] && _uid_line="    uid: '1001'"

	printf '%s%s\n' '#' 'cloud-config' >| "${_tmp_dir}/user-data"
	if [ "${_guest_id}" = "fb" ]; then
		cat <<- EOF >> "${_tmp_dir}/user-data"
			hostname: ${_vm_name}
			users:
			  - name: ${_vm_user}
			    groups: wheel
			    shell: /bin/sh
			    sudo: ALL=(ALL) NOPASSWD:ALL
			    ssh_authorized_keys:
			      - ${_pubkey}
			runcmd:
			  - "echo 'nameserver 1.1.1.1' > /etc/resolv.conf && echo 'nameserver 9.9.9.9' >> /etc/resolv.conf"
			  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && echo '${_pubkey}' >> /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"
			  - "sysrc sshd_enable=YES"
			  - "grep -q '^PermitRootLogin' /etc/ssh/sshd_config || echo 'PermitRootLogin prohibit-password' >> /etc/ssh/sshd_config"
			  - "grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || echo 'AcceptEnv HOST_OS LC_RAW_TTY' >> /etc/ssh/sshd_config"
			  - "service sshd restart || service sshd start"
		EOF
	elif [ "${_guest_id}" = "il" ]; then
		cat <<- EOF >> "${_tmp_dir}/user-data"
			hostname: ${_vm_name}
			ssh_authorized_keys:
			  - ${_pubkey}
			users:
			  - name: ${_vm_user}
			    shell: /bin/sh
			    sudo: ALL=(ALL) NOPASSWD:ALL
			    ssh_authorized_keys:
			      - ${_pubkey}
			runcmd:
			  - "if [ -n '${_vm_ip}' ] && [ -n '${_gw_ip}' ]; then ipadm delete-if vioif0 2> '/dev/null' || true; ipadm create-if vioif0 && ipadm create-addr -T static -a ${_vm_ip}/24 vioif0/v4; route -p add default ${_gw_ip} 2> '/dev/null' || route add default ${_gw_ip} || true; fi"
			  - "printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > /etc/resolv.conf"
			  - "cp /etc/nsswitch.dns /etc/nsswitch.conf 2> '/dev/null' || true"
			  - "usermod -P 'Primary Administrator' ${_vm_user} 2> '/dev/null' || true"
			  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && echo '${_pubkey}' >> /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"
			  - "grep -q '^PermitRootLogin' /etc/ssh/sshd_config || echo 'PermitRootLogin prohibit-password' >> /etc/ssh/sshd_config"
			  - "grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || echo 'AcceptEnv HOST_OS LC_RAW_TTY' >> /etc/ssh/sshd_config"
			  - "printf 'datasource_list: [ NoCloud, None ]\\n' > /etc/cloud/cloud.cfg.d/99_nocloud.cfg && touch /etc/cloud/cloud-init.disabled"
			  - "svcadm enable -r network/ssh || true; svcadm restart network/ssh || true"
		EOF
	else
		cat <<- EOF >> "${_tmp_dir}/user-data"
			hostname: ${_vm_name}
			manage_etc_hosts: true
			users:
			  - name: ${_vm_user}
			    shell: /bin/bash
			${_uid_line}
			    sudo: ALL=(ALL) NOPASSWD:ALL
			    ssh_authorized_keys:
			      - ${_pubkey}
			runcmd:
			  - "(getent group sudo > '/dev/null' 2>&1 && usermod -aG sudo ${_vm_user}) || (getent group wheel > '/dev/null' 2>&1 && usermod -aG wheel ${_vm_user}) || true"
			  - |
			    if [ -n '${_vm_ip}' ] && [ -n '${_gw_ip}' ] && command -v nmcli > "/dev/null" 2>&1 && ! ip -4 addr show | grep -q '${_vm_ip}/'; then
			      if [ -n '${_vm_mac}' ]; then
			        nmcli con add type ethernet con-name static-net0 ifname "*" ethernet.mac-address "${_vm_mac}" ipv4.method manual ipv4.addresses "${_vm_ip}/24" ipv4.gateway "${_gw_ip}" ipv4.dns "1.1.1.1,9.9.9.9" connection.autoconnect yes connection.autoconnect-priority 100 && nmcli con up static-net0 || true
			      else
			        _if=\$(ip -o link show | awk -F': ' '\$2 != "lo" { sub(/@.*/, "", \$2); print \$2; exit }')
			        [ -n "\${_if}" ] && nmcli con add type ethernet ifname "\${_if}" con-name static-net0 ipv4.method manual ipv4.addresses "${_vm_ip}/24" ipv4.gateway "${_gw_ip}" ipv4.dns "1.1.1.1,9.9.9.9" connection.autoconnect yes connection.autoconnect-priority 100 && nmcli con up static-net0 || true
			      fi
			    fi
			  - "grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || printf 'AcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config"
			  - "systemctl restart ssh || systemctl restart sshd || true"
		EOF
	fi

	if [ -n "${_vm_ip}" ] && [ -n "${_gw_ip}" ]; then
		if [ "${_guest_id}" = "fb" ]; then
			cat <<- EOF >| "${_tmp_dir}/network-config"
				version: 2
				ethernets:
				  net0:
				    match:
				      name: "vtnet0"
				    addresses:
				      - ${_vm_ip}/24
				    gateway4: ${_gw_ip}
				    nameservers:
				      addresses:
				        - 1.1.1.1
				        - 9.9.9.9
			EOF
		elif [ "${_guest_id}" = "il" ]; then
			cat <<- EOF >| "${_tmp_dir}/network-config"
				version: 2
				ethernets:
				  net0:
				    match:
				      name: "vioif0"
				    addresses:
				      - ${_vm_ip}/24
				    gateway4: ${_gw_ip}
				    nameservers:
				      addresses:
				        - 1.1.1.1
				        - 9.9.9.9
			EOF
		elif [ -n "${_vm_mac}" ]; then
			cat <<- EOF >| "${_tmp_dir}/network-config"
				version: 2
				ethernets:
				  net0:
				    match:
				      macaddress: "${_vm_mac}"
				    dhcp4: false
				    addresses:
				      - ${_vm_ip}/24
				    routes:
				      - to: default
				        via: ${_gw_ip}
				    nameservers:
				      addresses:
				        - 1.1.1.1
				        - 9.9.9.9
			EOF
		else
			cat <<- EOF >| "${_tmp_dir}/network-config"
				version: 2
				ethernets:
				  net0:
				    match:
				      name: "e*"
				    dhcp4: false
				    addresses:
				      - ${_vm_ip}/24
				    routes:
				      - to: default
				        via: ${_gw_ip}
				    nameservers:
				      addresses:
				        - 1.1.1.1
				        - 9.9.9.9
			EOF
		fi
	fi

	if ! _vm_pack_iso "${_tmp_dir}" "${_out_iso}" "cidata"; then
		rm -rf "${_tmp_dir}"
		trap - EXIT INT TERM
		_ui_err "Nenhum criador de ISO encontrado (makefs/xorriso/genisoimage/hdiutil)."
		return 1
	fi
	rm -rf "${_tmp_dir}"
	trap - EXIT INT TERM
}

_vm_provision_netbsd_offline() {
	_nb_img="$1"; _nb_user="${2:-netbsd}"; _nb_key="${3:-}"; _nb_ip="${4:-}"; _nb_gw="${5:-}"
	command -v mdconfig > "/dev/null" 2>&1 || return 1
	_nb_md="$(${ELEVATE} mdconfig -a -t vnode -f "${_nb_img}" 2> "/dev/null" || true)"
	[ -n "${_nb_md}" ] || return 1
	${ELEVATE} gpart recover "${_nb_md}" > "/dev/null" 2>&1 || true
	_nb_mnt="$(mktemp -d)"; _nb_ok=0; _nb_err=""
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
	if [ "${_nb_ok}" -ne 1 ]; then
		gpart show "${_nb_md}" >&2 2> "/dev/null" || true
		[ -n "${_nb_err}" ] && _ui_warn "Detalhes UFS NetBSD: ${_nb_err}" >&2
	fi
	${ELEVATE} mdconfig -d -u "${_nb_md}" > "/dev/null" 2>&1 || true
	rmdir "${_nb_mnt}" 2> "/dev/null" || true
	[ "${_nb_ok}" -eq 1 ]
}

_vm_patch_netbsd_serial() {
	_vm_provision_netbsd_offline "$1" || true
}
