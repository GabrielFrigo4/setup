#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Shared Zero-Touch VM Provisioning Helpers
# ----------------------------------------------------------------
set -eu

_vm_require_bare_metal() {
	_venv="${DETECTED_VIRT_ENV:-$(command -v _detect_virt_env > "/dev/null" 2>&1 && _detect_virt_env || echo "bare-metal")}"
	if [ "${_venv}" != "bare-metal" ]; then
		_ui_err "Operação '${1:-vm}' bloqueada: ambiente '${_venv}' detectado (VMs exigem bare-metal)."
		return 1
	fi
	return 0
}

_vm_host_arch() {
	case "$(uname -m 2> "/dev/null" || echo x86_64)" in
		arm64|aarch64) echo "arm64" ;;
		*)             echo "amd64" ;;
	esac
}

_vm_find_ssh_pubkey() {
	for _k in "${VM_SSH_PUBKEY:-}" "${HOME}/.ssh/id_ed25519.pub" "${HOME}/.ssh/id_ecdsa.pub" "${HOME}/.ssh/id_rsa.pub"; do
		[ -n "${_k}" ] && [ -r "${_k}" ] && { head -n 1 "${_k}"; return 0; }
	done
	return 1
}

_vm_default_user() {
	case "$1" in
		lx) echo "${LINUX_HOST_USER:-debian}" ;;
		fb) echo "${FREEBSD_HOST_USER:-${FREEBSD_USER:-freebsd}}" ;;
		ob) echo "${OPENBSD_HOST_USER:-${OPENBSD_USER:-openbsd}}" ;;
		nb) echo "${NETBSD_HOST_USER:-${NETBSD_USER:-netbsd}}" ;;
		il) echo "${ILLUMOS_HOST_USER:-${ILLUMOS_USER:-omnios}}" ;;
		*)  echo "${USER:-admin}" ;;
	esac
}

_vm_default_ip() {
	case "$1" in
		lx) echo "${LINUX_HOST_IP:-192.168.8.2}" ;;
		fb) echo "${FREEBSD_HOST_IP:-${FREEBSD_IP:-192.168.8.3}}" ;;
		ob) echo "${OPENBSD_HOST_IP:-${OPENBSD_IP:-192.168.8.4}}" ;;
		nb) echo "${NETBSD_HOST_IP:-${NETBSD_IP:-192.168.8.5}}" ;;
		il) echo "${ILLUMOS_HOST_IP:-${ILLUMOS_IP:-192.168.8.6}}" ;;
		*)  echo "" ;;
	esac
}

_vm_find_vault_key() {
	_ws_root="${WORKSPACE_DIR:-${HOME}/Workspace}"
	for _k in \
		"${VAULT_KEY_PATH:-}" \
		"${VAULT_DIR:-}/keys/vault.key" \
		"${HOME}/.local/share/vault/keys/vault.key" \
		"${_ws_root}/Environment/Vault/keys/vault.key" \
		"${HOME}/Workspace/Environment/Vault/keys/vault.key"; do
		[ -n "${_k}" ] && [ -r "${_k}" ] && { printf '%s\n' "${_k}"; return 0; }
	done
	return 1
}

_vm_push_vault_key() {
	_sbase="$1"; _target="$2"; _vdst="$3"
	_kfile="$(_vm_find_vault_key || true)"
	if [ -z "${_kfile}" ]; then
		_ui_warn "Chave vault.key não encontrada no host; execute 'vlt unlock' no guest."
		return 0
	fi
	_ui_sub "Transferindo vault.key (0600) e destravando Vault em ${_target}..."
	${_sbase} "${_target}" /bin/sh -s -- "${_vdst}" < "${_kfile}" << 'EOF'
set -eu
umask 077
_vd="$1"
mkdir -p "${_vd}/keys"
chmod 0700 "${_vd}" "${_vd}/keys" 2> "/dev/null" || true
cat > "${_vd}/keys/vault.key"
chmod 0600 "${_vd}/keys/vault.key"
command -v git-crypt > "/dev/null" 2>&1 && (cd "${_vd}" && git-crypt unlock keys/vault.key) || true
EOF
}

_vm_default_gw() {
	echo "${LINUX_HOST_GATEWAY:-192.168.8.1}"
}

_vm_clean_known_hosts() {
	_host="${1:-}"; _port="${2:-22}"
	[ -n "${_host}" ] && [ -f "${HOME}/.ssh/known_hosts" ] && command -v ssh-keygen > "/dev/null" 2>&1 || return 0
	[ "${_port}" != "22" ] && ssh-keygen -R "[${_host}]:${_port}" > "/dev/null" 2>&1 || ssh-keygen -R "${_host}" > "/dev/null" 2>&1 || true
}

_vm_image_cache_dir() {
	if [ -n "${VM_IMAGE_CACHE:-}" ]; then echo "${VM_IMAGE_CACHE}"
	elif [ "$(uname -s 2> "/dev/null")" = "FreeBSD" ] && [ -d "/zroot/vm/.iso" ] && [ -w "/zroot/vm/.iso" ]; then echo "/zroot/vm/.iso"
	else echo "${XDG_CACHE_HOME:-${HOME}/.cache}/vm-images"; fi
}

_vm_pack_iso() {
	_src_dir="$1"; _out_iso="$2"; _vol_id="${3:-cidata}"
	command -v makefs > "/dev/null" 2>&1 && makefs -t cd9660 -o "rockridge,label=${_vol_id}" "${_out_iso}" "${_src_dir}" > "/dev/null" 2>&1 && return 0
	command -v xorriso > "/dev/null" 2>&1 && xorriso -as mkisofs -output "${_out_iso}" -volid "${_vol_id}" -joliet -rock "${_src_dir}" > "/dev/null" 2>&1 && return 0
	command -v genisoimage > "/dev/null" 2>&1 && genisoimage -output "${_out_iso}" -volid "${_vol_id}" -joliet -rock "${_src_dir}" > "/dev/null" 2>&1 && return 0
	command -v mkisofs > "/dev/null" 2>&1 && mkisofs -output "${_out_iso}" -volid "${_vol_id}" -joliet -rock "${_src_dir}" > "/dev/null" 2>&1 && return 0
	command -v hdiutil > "/dev/null" 2>&1 && hdiutil makehybrid -o "${_out_iso}" -iso -joliet -default-volume-name "${_vol_id}" "${_src_dir}" > "/dev/null" 2>&1 && return 0
	return 1
}

_vm_build_cidata_iso() {
	_guest_id="$1"
	_vm_name="$2"
	_vm_user="$3"
	_vm_ip="$4"
	_gw_ip="$5"
	_out_iso="$6"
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
			users:
			  - name: ${_vm_user}
			    groups: staff
			    sudo: ALL=(ALL) NOPASSWD:ALL
			    ssh_authorized_keys:
			      - ${_pubkey}
			runcmd:
			  - "ipadm show-if vioif0 > '/dev/null' 2>&1 || ipadm create-if vioif0 || true"
			  - "ipadm show-addr vioif0/v4 > '/dev/null' 2>&1 || ipadm create-addr -T static -a ${_vm_ip}/24 vioif0/v4 || true"
			  - "route -p add default ${_gw_ip} || true"
			  - "cp /etc/nsswitch.dns /etc/nsswitch.conf || true"
			  - "printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf"
			  - "grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || printf 'AcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config"
			  - "svcadm restart ssh || true"
		EOF
	else
		cat <<- EOF >> "${_tmp_dir}/user-data"
			hostname: ${_vm_name}
			manage_etc_hosts: true
			users:
			  - name: ${_vm_user}
			    groups: [sudo]
			    shell: /bin/bash
			${_uid_line}
			    sudo: ALL=(ALL) NOPASSWD:ALL
			    ssh_authorized_keys:
			      - ${_pubkey}
			runcmd:
			  - "grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || printf 'AcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config"
			  - "systemctl restart ssh || systemctl restart sshd || true"
		EOF
	fi

	if [ -n "${_vm_ip}" ] && [ -n "${_gw_ip}" ]; then
		if [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "il" ]; then
			_if_name="vtnet0"
			[ "${_guest_id}" = "il" ] && _if_name="vioif0"
			cat <<- EOF >| "${_tmp_dir}/network-config"
				version: 2
				ethernets:
				  net0:
				    match:
				      name: "${_if_name}"
				    addresses:
				      - ${_vm_ip}/24
				    gateway4: ${_gw_ip}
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
				      name: "en*"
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
