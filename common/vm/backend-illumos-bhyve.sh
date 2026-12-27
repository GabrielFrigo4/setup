#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: illumos Native Bhyve VM Manager (zadm/zoneadm)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/windows-unattend.sh"

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-illumos-bhyve.sh <create|start|stop|restart|status|console|destroy|snapshot|ip> <nome> [args...]"; exit 1; }

_elev=""
[ "$(id -u)" -ne 0 ] && _elev="${ELEVATE:-pfexec}"

_zadm_available() {
	command -v zadm > "/dev/null" 2>&1
}

_zone_zpool() {
	zpool list -H -o name 2> "/dev/null" | head -n 1 || echo "rpool"
}

case "${_action}" in
	create)
		_guest_id="${1:-ix}"
		_img_path="${2:-}"
		_vm_user="${3:-$(_vm_default_user "${_guest_id}")}"
		_vm_ip="${4:-$(_vm_default_ip "${_guest_id}")}"
		_ram="${5:-2G}"
		_cpus="${6:-2}"
		_disk="${7:-20G}"
		_gw_ip="$(_vm_default_gw)"
		_pool="$(_zone_zpool)"
		_zvol="${_pool}/zones/${_vm_name}/root"
		_vnic="${_vm_name}0"

		_ui_step "Criando VM bhyve '${_vm_name}' (${_guest_id}, ${_ram}, ${_cpus} vCPU) no illumos..."
		if ! _zadm_available && ! command -v zoneadm > "/dev/null" 2>&1; then
			_ui_err "Nem zadm nem zoneadm encontrados neste host illumos."
			exit 1
		fi

		${_elev} zfs create -p "${_pool}/zones/${_vm_name}" 2> "/dev/null" || true
		${_elev} zfs create -V "${_disk}" "${_zvol}" 2> "/dev/null" || true
		if [ "${_guest_id}" != "ob" ] && [ "${_guest_id}" != "wn" ] && [ -n "${_img_path}" ] && [ -f "${_img_path}" ]; then
			_ui_sub "Gravando imagem base em /dev/zvol/rdsk/${_zvol}..."
			case "${_img_path}" in
				*.qcow2)
					if ! command -v qemu-img > "/dev/null" 2>&1; then
						_ui_err "qemu-img ausente para converter '${_img_path}' em raw no illumos."
						exit 1
					fi
					${_elev} qemu-img convert -n -f qcow2 -O raw "${_img_path}" "/dev/zvol/rdsk/${_zvol}"
					;;
				*)
					${_elev} dd if="${_img_path}" of="/dev/zvol/rdsk/${_zvol}" bs=4m 2> "/dev/null" || \
						${_elev} dd if="${_img_path}" of="/dev/zvol/rdsk/${_zvol}" bs=1048576 2> "/dev/null"
					;;
			esac
		fi

		_ci_iso="/zones/${_vm_name}/cidata.iso"
		_win_bootrom=""
		${_elev} mkdir -p "/zones/${_vm_name}" 2> "/dev/null" || true
		case "${_guest_id}" in
			lx|fb|ix)
				_tmp_ci="$(mktemp -d)"
				if _vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "${_vm_ip}" "${_gw_ip}" "${_tmp_ci}/cidata.iso"; then
					${_elev} mv -f "${_tmp_ci}/cidata.iso" "${_ci_iso}"
				else
					_ci_iso=""
				fi
				rm -rf "${_tmp_ci}"
				;;
			wn)
				_ci_iso="/zones/${_vm_name}/autounattend.iso"
				_tmp_ci="$(mktemp -d)"
				if _vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "${_vm_ip}" "${_gw_ip}" "${_tmp_ci}/autounattend.iso"; then
					${_elev} mv -f "${_tmp_ci}/autounattend.iso" "${_ci_iso}"
				else
					_ci_iso=""
				fi
				rm -rf "${_tmp_ci}"
				_win_bootrom=", \"bootrom\": \"BHYVE_RELEASE\""
				;;
			*)
				_ci_iso=""
				;;
		esac

		if command -v dladm > "/dev/null" 2>&1 && ! dladm show-vnic "${_vnic}" > "/dev/null" 2>&1; then
			_phys="$(dladm show-phys -p -o LINK 2> "/dev/null" | head -n 1 || true)"
			[ -n "${_phys}" ] && ${_elev} dladm create-vnic -l "${_phys}" "${_vnic}" > "/dev/null" 2>&1 || true
		fi

		_cdrom_json=""
		if [ "${_guest_id}" = "wn" ]; then
			_cdrom_json=", \"cdrom\": [ \"${_img_path}\""
			[ -n "${VM_VIRTIO_ISO:-}" ] && _cdrom_json="${_cdrom_json}, \"${VM_VIRTIO_ISO}\""
			[ -n "${_ci_iso}" ] && [ -f "${_ci_iso}" ] && _cdrom_json="${_cdrom_json}, \"${_ci_iso}\""
			_cdrom_json="${_cdrom_json} ]"
		elif [ -n "${_ci_iso}" ] && [ -f "${_ci_iso}" ]; then
			_cdrom_json=", \"cdrom\": \"${_ci_iso}\""
		fi

		if _zadm_available; then
			_vnc_json=""
			[ "${VM_GUI:-0}" = "1" ] && _vnc_json=", \"vnc\": \"on\""
			_cfg="$(mktemp)"
			cat <<- EOF >| "${_cfg}"
			{
			  "brand": "bhyve",
			  "zonename": "${_vm_name}",
			  "zonepath": "/zones/${_vm_name}",
			  "autoboot": "false",
			  "ip-type": "exclusive",
			  "ram": "${_ram}",
			  "vcpus": "${_cpus}",
			  "bootdisk": { "path": "${_zvol}" },
			  "net": [ { "physical": "${_vnic}", "global-nic": "auto" } ]${_win_bootrom}${_cdrom_json}${_vnc_json}
			}
			EOF
			${_elev} zadm create -b bhyve "${_vm_name}" < "${_cfg}" || true
			rm -f "${_cfg}"
			${_elev} zadm start "${_vm_name}" || true
		else
			_zcfg="$(mktemp)"
			cat <<- EOF >| "${_zcfg}"
			create -t OMNIbhyve
			set zonepath=/zones/${_vm_name}
			set autoboot=false
			set ip-type=exclusive
			add attr
			set name=ram
			set type=string
			set value=${_ram}
			end
			add attr
			set name=vcpus
			set type=string
			set value=${_cpus}
			end
			add attr
			set name=bootdisk
			set type=string
			set value=${_zvol}
			end
			add device
			set match=/dev/zvol/rdsk/${_zvol}
			end
			add net
			set physical=${_vnic}
			end
			verify
			commit
			EOF
			${_elev} zonecfg -z "${_vm_name}" -f "${_zcfg}"
			rm -f "${_zcfg}"
			${_elev} zoneadm -z "${_vm_name}" install
			${_elev} zoneadm -z "${_vm_name}" boot
		fi
		if [ "${_guest_id}" = "ob" ] || [ "${_guest_id}" = "nb" ]; then
			_ui_warn "Guest '${_guest_id}' iniciado em bhyve illumos sem PTY; conclua via PXE/autoinstall(8) ou console nativo."
		fi
		_ui_ok "VM bhyve '${_vm_name}' criada no illumos!"
		;;
	start)
		if _zadm_available; then ${_elev} zadm start "${_vm_name}"; else ${_elev} zoneadm -z "${_vm_name}" boot; fi
		;;
	stop)
		if _zadm_available; then ${_elev} zadm stop "${_vm_name}" || ${_elev} zadm poweroff "${_vm_name}"; else ${_elev} zoneadm -z "${_vm_name}" shutdown || ${_elev} zoneadm -z "${_vm_name}" halt; fi
		;;
	restart)
		if _zadm_available; then ${_elev} zadm reboot "${_vm_name}"; else ${_elev} zoneadm -z "${_vm_name}" reboot; fi
		;;
	status)
		if _zadm_available; then ${_elev} zadm list "${_vm_name}" 2> "/dev/null" || ${_elev} zadm list; else ${_elev} zoneadm -z "${_vm_name}" list -v 2> "/dev/null" || ${_elev} zoneadm list -cv; fi
		;;
	console)
		if _zadm_available; then ${_elev} zadm console "${_vm_name}"; else ${_elev} zlogin -C "${_vm_name}"; fi
		;;
	snapshot)
		_snap="${1:-snap-$(date +%Y%m%d-%H%M%S)}"
		_pool="$(_zone_zpool)"
		${_elev} zfs snapshot -r "${_pool}/zones/${_vm_name}@${_snap}"
		_ui_ok "Snapshot ZFS criado: ${_pool}/zones/${_vm_name}@${_snap}"
		;;
	ip)
		_gid=""
		case "${_vm_name}" in
			debian|devuan|rocky|almalinux|fedora|alpine|arch|artix|gentoo|void|chimera|lx*) _gid="lx" ;;
			freebsd|FreeBSD|fb*) _gid="fb" ;;
			openbsd|OpenBSD|ob*) _gid="ob" ;;
			netbsd|NetBSD|nb*)   _gid="nb" ;;
			omnios|OmniOS|ix*)   _gid="ix" ;;
			windows|Windows|wn*) _gid="wn" ;;
		esac
		printf '%s\n' "$(_vm_default_ip "${_gid}")"
		;;
	destroy)
		_ui_step "Removendo VM bhyve '${_vm_name}' do illumos..."
		if _zadm_available; then
			${_elev} zadm poweroff "${_vm_name}" > "/dev/null" 2>&1 || true
			${_elev} zadm delete -f "${_vm_name}" > "/dev/null" 2>&1 || true
		else
			${_elev} zoneadm -z "${_vm_name}" halt > "/dev/null" 2>&1 || true
			${_elev} zoneadm -z "${_vm_name}" uninstall -F > "/dev/null" 2>&1 || true
			${_elev} zonecfg -z "${_vm_name}" delete -F > "/dev/null" 2>&1 || true
		fi
		_pool="$(_zone_zpool)"
		${_elev} zfs destroy -rf "${_pool}/zones/${_vm_name}" > "/dev/null" 2>&1 || true
		_clean_ip=""
		case "${_vm_name}" in
			debian|devuan|rocky|almalinux|fedora|alpine|arch|artix|gentoo|void|chimera) _clean_ip="$(_vm_default_ip lx)" ;;
			freebsd|FreeBSD) _clean_ip="$(_vm_default_ip fb)" ;;
			openbsd|OpenBSD) _clean_ip="$(_vm_default_ip ob)" ;;
			netbsd|NetBSD)   _clean_ip="$(_vm_default_ip nb)" ;;
			omnios|OmniOS)   _clean_ip="$(_vm_default_ip ix)" ;;
			windows|Windows) _clean_ip="$(_vm_default_ip wn)" ;;
		esac
		[ -n "${_clean_ip}" ] && _vm_clean_known_hosts "${_clean_ip}" 22
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM bhyve '${_vm_name}' removida."
		;;
	*)
		_ui_err "Ação desconhecida: ${_action}"
		exit 1
		;;
esac
