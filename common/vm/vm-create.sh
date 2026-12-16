#!/usr/bin/env sh
# ----------------------------------------------------------------
# Entrypoint: Unified Zero-Touch VM Provisioner
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/profile.sh"
. "${_setup_root}/common/vm/windows-unattend.sh"

_guest_id="${1:-}"
[ "$#" -ge 1 ] && shift 1 || { _ui_err "Uso: vm-create.sh <lx|fb|ob|nb|ix|wn|mx|ad> [--name N] [--virgin|--shell|--env|--server|--dev|--icpc|--contest] [--distro D] [--iso PATH] [--gui|-g|--cli] [--dry-run]"; exit 1; }

_vm_require_bare_metal "vm-create (${_guest_id})" || exit 1

_vm_name=""; _vm_name_explicit=0; _vm_user_explicit=0; _req_distro=""; _iso_path=""
case "${_guest_id}" in
	lx) _vm_name="${LINUX_VM_NAME:-debian}" ;;
	fb) _vm_name="${FREEBSD_VM_NAME:-freebsd}" ;;
	ob) _vm_name="${OPENBSD_VM_NAME:-openbsd}" ;;
	nb) _vm_name="${NETBSD_VM_NAME:-netbsd}" ;;
	ix) _vm_name="${ILLUMOS_VM_NAME:-omnios}" ;;
	wn) _vm_name="${WINDOWS_VM_NAME:-windows}" ;;
	mx) _vm_name="${MACOS_VM_NAME:-macos}" ;;
	ad) _vm_name="${ANDROID_VM_NAME:-android}" ;;
	*)  _ui_err "Guest inválido '${_guest_id}'. Use lx, fb, ob, nb, ix, wn, mx ou ad."; exit 1 ;;
esac

_vm_user="$(_vm_default_user "${_guest_id}")"; _vm_ip=""; _vm_ip_explicit=0
_ram="${VM_RAM:-2G}"; _cpus="${VM_CPUS:-2}"; _disk="${VM_DISK:-20G}"
_ram_explicit=0; _disk_explicit=0; _keep_image=0; _dry_run=0
_req_ver=""; _req_fs="ufs"; _no_verify=0; _vm_gui="${VM_GUI:-0}"; _req_engine=""
_prov_reset

while [ "$#" -gt 0 ]; do
	case "$1" in
		--name)       [ "$#" -ge 2 ] || exit 1; _vm_name="$2"; _vm_name_explicit=1; shift 2 ;;
		--name=*)     _vm_name="${1#*=}"; _vm_name_explicit=1; shift ;;
		--ram)        [ "$#" -ge 2 ] || exit 1; _ram="$2"; _ram_explicit=1; shift 2 ;;
		--ram=*)      _ram="${1#*=}"; _ram_explicit=1; shift ;;
		--cpus)       [ "$#" -ge 2 ] || exit 1; _cpus="$2"; shift 2 ;;
		--cpus=*)     _cpus="${1#*=}"; shift ;;
		--disk)       [ "$#" -ge 2 ] || exit 1; _disk="$2"; _disk_explicit=1; shift 2 ;;
		--disk=*)     _disk="${1#*=}"; _disk_explicit=1; shift ;;
		--user)       [ "$#" -ge 2 ] || exit 1; _vm_user="$2"; _vm_user_explicit=1; shift 2 ;;
		--user=*)     _vm_user="${1#*=}"; _vm_user_explicit=1; shift ;;
		--ip)         [ "$#" -ge 2 ] || exit 1; _vm_ip="$2"; _vm_ip_explicit=1; shift 2 ;;
		--ip=*)       _vm_ip="${1#*=}"; _vm_ip_explicit=1; shift ;;
		--version)    [ "$#" -ge 2 ] || exit 1; _req_ver="$2"; shift 2 ;;
		--version=*)  _req_ver="${1#*=}"; shift ;;
		--fs)         [ "$#" -ge 2 ] || exit 1; _req_fs="$2"; shift 2 ;;
		--fs=*)       _req_fs="${1#*=}"; shift ;;
		--distro)     [ "$#" -ge 2 ] || exit 1; _req_distro="$2"; shift 2 ;;
		--distro=*)   _req_distro="${1#*=}"; shift ;;
		--iso)        [ "$#" -ge 2 ] || exit 1; _iso_path="$2"; shift 2 ;;
		--iso=*)      _iso_path="${1#*=}"; shift ;;
		--engine)     [ "$#" -ge 2 ] || exit 1; _req_engine="$2"; shift 2 ;;
		--engine=*)   _req_engine="${1#*=}"; shift ;;
		--gui|-g)     _vm_gui=1; shift ;;
		--cli)        _vm_gui=0; shift ;;
		--no-verify)  _no_verify=1; shift ;;
		--keep-image) _keep_image=1; shift ;;
		-n|--dry-run) _dry_run=1; shift ;;
		-h|--help)
			cat <<- 'EOF'
				Uso: vm-create.sh <lx|fb|ob|nb|ix|wn|mx|ad> [opções]
				  --name NOME          Nome da VM
				  --ram 2G             Memória RAM alocada
				  --cpus 2             Número de vCPUs
				  --disk 20G           Tamanho do disco
				  --ip IP              IP estático (Bhyve)
				  --version VER        Versão específica da imagem (padrão: mais recente)
				  --fs ufs|zfs         Filesystem da imagem FreeBSD (padrão: ufs)
				  --distro D           Distro Linux para lx: debian (padrão) ou rocky
				  --iso CAMINHO        ISO local opcional para guest wn (Windows)
				  --no-verify          Ignora verificação de checksum (não recomendado)
				  --virgin|--shell|--env|--server|--dev|--icpc|--contest  Perfis (padrão: --env)
				  --setup [PERFIL]     Clona e executa setup.sh <perfil>
				  --with CAMADAS       Composição livre: shell,profile,setup,setup:X,vault,nfs,all
				  --vault              Clona Vault privado via ssh -A (opt-in)
				  --share [DIR]        Espelha $HOME (ou DIR) RW (--share-ro para RO, --no-share desliga)
				  --gui, -g | --cli    Modo gráfico (VNC/SPICE) ou serial headless (padrão: --cli)
				  --engine E           Engine Android (waydroid|emulator|x86)
				  --keep-image         Preserva imagem base em cache após criação
				  --no-bootstrap       Alias de --virgin
				  -n, --dry-run        Valida URL de imagem e parâmetros sem criar VM
			EOF
			exit 0
			;;
		*)
			if _prov_consume_flag "$@"; then
				[ "$#" -ge "${_prov_shift}" ] && shift "${_prov_shift}"
			else
				_ui_err "Opção desconhecida: $1"
				exit 1
			fi
			;;
	esac
done

if [ "${_vm_gui}" -eq 1 ] && [ "${DETECTED_OS}" = "openbsd" ]; then
	_ui_err "OpenBSD vmm(4)/vmd(8) não suporta framebuffer gráfico (--gui); use modo --cli (serial)."
	exit 1
fi
export VM_GUI="${_vm_gui}"
if [ "${_guest_id}" = "ad" ]; then
	_ad_args="--ram ${_ram} --cpus ${_cpus} --disk ${_disk}"
	[ -n "${_req_engine}" ] && _ad_args="${_ad_args} --engine ${_req_engine}"
	[ -n "${_iso_path}" ] && _ad_args="${_ad_args} --iso ${_iso_path}"
	[ "${_vm_gui}" -eq 1 ] && _ad_args="${_ad_args} --gui" || _ad_args="${_ad_args} --cli"
	[ "${_dry_run}" -eq 1 ] && _ad_args="${_ad_args} --dry-run"
	# shellcheck disable=SC2086
	exec sh "${_setup_root}/common/vm/backend-android.sh" create "${_vm_name}" ${_ad_args}
fi

if [ "${_guest_id}" = "lx" ] && [ "${_req_distro}" = "rocky" ]; then
	[ "${_vm_name_explicit}" -eq 0 ] && _vm_name="${ROCKY_VM_NAME:-rocky}"
	[ "${_vm_user_explicit}" -eq 0 ] && _vm_user="${ROCKY_HOST_USER:-rocky}"
fi

if [ "${_vm_ip_explicit}" -eq 0 ] || [ -z "${_vm_ip}" ]; then
	_vm_ip="$(_vm_alloc_ip "${_guest_id}" "${_vm_name}")"
fi

_img_fmt="qcow2"
{ [ "${DETECTED_OS}" = "freebsd" ] || [ "${DETECTED_OS}" = "illumos" ]; } && _img_fmt="raw"

_img_args="--format ${_img_fmt} --fs ${_req_fs}"
[ -n "${_req_ver}" ] && _img_args="${_img_args} --version ${_req_ver}"
[ -n "${_req_distro}" ] && _img_args="${_img_args} --distro ${_req_distro}"
[ "${_no_verify}" -eq 1 ] && _img_args="${_img_args} --no-verify"

if [ "${_guest_id}" = "mx" ]; then
	if [ "${DETECTED_OS}" != "macos" ]; then
		_ui_err "Guest 'mx' (macOS VM) é exclusivo de hosts macOS (Virtualization.framework / IPSW automático; SO atual: '${DETECTED_OS}')."
		exit 1
	fi
	[ "${_ram_explicit}" -eq 0 ] && [ -z "${VM_RAM:-}" ] && _ram="4G"
	[ "${_cpus}" -lt 4 ] 2> "/dev/null" && _cpus="4"
	[ "${_disk_explicit}" -eq 0 ] && [ -z "${VM_DISK:-}" ] && _disk="40G"
	if [ "${_dry_run}" -eq 1 ]; then
		_ui_ok "Dry-run vm-create (mx -> ${_vm_name}, ${_ram}, ${_cpus} vCPU, ${_disk}, host=${DETECTED_OS}, ipsw=auto, perfil=$(_prov_summary))."
		exit 0
	fi
fi

if [ "${_guest_id}" = "wn" ]; then
	[ "${_ram_explicit}" -eq 0 ] && [ -z "${VM_RAM:-}" ] && _ram="4G"
	[ "${_disk_explicit}" -eq 0 ] && [ -z "${VM_DISK:-}" ] && _disk="40G"
	if [ "${_dry_run}" -eq 1 ]; then
		_vm_resolve_windows_iso "${_iso_path}" 1 > "/dev/null"
		_vm_resolve_virtio_win_iso 1 > "/dev/null"
		_ui_ok "Dry-run vm-create (wn -> ${_vm_name}, ${_ram}, ${_cpus} vCPU, ${_disk}, host=${DETECTED_OS}, iso=${_iso_path:-auto}, perfil=$(_prov_summary))."
		exit 0
	fi
fi

if [ "${_dry_run}" -eq 1 ]; then
	# shellcheck disable=SC2086
	sh "${_setup_root}/common/vm/images.sh" ${_img_args} --dry-run "${_guest_id}"
	_ui_ok "Dry-run vm-create (${_guest_id} -> ${_vm_name}, ${_ram}, ${_cpus} vCPU, ${_disk}, fs=${_req_fs}, host=${DETECTED_OS}, perfil=$(_prov_summary))."
	exit 0
fi

_prov_prompt_interactive "${_vm_name} (${_guest_id})"
[ -n "${_prov_share_dir:-}" ] && export VM_SHARE_DIR="${_prov_share_dir}"

if [ "${_guest_id}" = "mx" ]; then
	_img_path="ipsw:auto"
elif [ "${_guest_id}" = "wn" ]; then
	_img_path="$(_vm_resolve_windows_iso "${_iso_path}" 0)"
	_virtio_iso="$(_vm_resolve_virtio_win_iso 0)"
	export VM_VIRTIO_ISO="${_virtio_iso}"
else
	# shellcheck disable=SC2086
	_img_path="$(sh "${_setup_root}/common/vm/images.sh" ${_img_args} "${_guest_id}")"
fi
_cleanup_vm_cache() {
	if [ "${_keep_image}" -eq 0 ] && [ -n "${_img_path:-}" ]; then
		[ -f "${_img_path}" ] && rm -f "${_img_path}" 2> "/dev/null" || true
		case "${_img_path}" in
			*-bsd.rd)
				rm -f "${_img_path%-bsd.rd}-BOOTX64.EFI" "${_img_path%-bsd.rd}-BOOTAA64.EFI" 2> "/dev/null" || true
				;;
		esac
		_cache_dir="${XDG_CACHE_HOME:-${HOME}/.cache}/vm-images"
		[ -d "${_cache_dir}" ] && rmdir "${_cache_dir}" 2> "/dev/null" || true
	fi
}
trap '_cleanup_vm_cache' EXIT INT TERM

_ssh_port=22

case "${DETECTED_OS}" in
	freebsd) sh "${_setup_root}/common/vm/backend-bhyve.sh" create "${_vm_name}" "${_guest_id}" "${_img_path}" "${_vm_user}" "${_vm_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
	illumos) sh "${_setup_root}/common/vm/backend-illumos-bhyve.sh" create "${_vm_name}" "${_guest_id}" "${_img_path}" "${_vm_user}" "${_vm_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
	linux)
		sh "${_setup_root}/common/vm/backend-kvm.sh" create "${_vm_name}" "${_guest_id}" "${_img_path}" "${_vm_user}" "${_vm_ip}" "${_ram}" "${_cpus}" "${_disk}"
		[ "${_guest_id}" = "wn" ] && _vm_ip="" || _vm_ip="$(_vm_kvm_resolve_ip "${_vm_name}" 15 || true)"
		;;
	macos|netbsd)
		if [ "${_guest_id}" = "mx" ] && [ "${DETECTED_OS}" = "macos" ]; then
			sh "${_setup_root}/common/vm/backend-macos-vz.sh" create "${_vm_name}" "${_vm_user}" "${_ram}" "${_cpus}" "${_disk}"
			_vm_ip="$(sh "${_setup_root}/common/vm/backend-macos-vz.sh" ip "${_vm_name}" 2> "/dev/null" || true)"
		else
			sh "${_setup_root}/common/vm/backend-qemu.sh" create "${_vm_name}" "${_guest_id}" "${_img_path}" "${_vm_user}" "127.0.0.1" "${_ram}" "${_cpus}" "${_disk}"
			_vm_ip="127.0.0.1"
			_ssh_port="$(sh "${_setup_root}/common/vm/backend-qemu.sh" port "${_vm_name}" "${_guest_id}")"
		fi
		;;
	openbsd) sh "${_setup_root}/common/vm/backend-vmm.sh" create "${_vm_name}" "${_guest_id}" "${_img_path}" "${_vm_user}" "${_vm_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
	windows)
		_tmp_dir="$(mktemp -d)"
		_ci_iso=""
		_win_img="${_img_path}"
		if [ "${_guest_id}" = "wn" ]; then
			_ci_iso="${_tmp_dir}/autounattend.iso"
			_vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "" "" "${_ci_iso}"
		elif [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
			_ci_iso="${_tmp_dir}/cidata.iso"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_ci_iso}"
		fi
		if command -v cygpath > "/dev/null" 2>&1; then
			[ -n "${_ci_iso}" ] && _ci_iso="$(cygpath -w "${_ci_iso}")"
			_win_img="$(cygpath -w "${_img_path}")"
		fi
		_ps_exe="pwsh.exe"; command -v pwsh.exe > "/dev/null" 2>&1 || _ps_exe="pwsh"
		_win_ps="$(cygpath -w "${_setup_root}/common/vm/backend-hyperv.ps1" 2> "/dev/null" || echo "${_setup_root}/common/vm/backend-hyperv.ps1")"
		"${_ps_exe}" -NoProfile -ExecutionPolicy Bypass -File "${_win_ps}" create "${_vm_name}" \
			-GuestId "${_guest_id}" -ImagePath "${_win_img}" -IsoPath "${_ci_iso}" -Memory "${_ram}" -Cpus "${_cpus}" -DiskSize "${_disk}"
		rm -rf "${_tmp_dir}"
		_vm_ip="$("${_ps_exe}" -NoProfile -ExecutionPolicy Bypass -File "${_win_ps}" ip "${_vm_name}" | tr -d '\r' | head -n 1 || true)"
		;;
	*)
		_ui_err "Criação automática de VM não suportada em '${DETECTED_OS}'."
		exit 1
		;;
esac

_vm_state_save "${_vm_name}" "${_guest_id}" "${_vm_user}" "${_vm_ip}" "${_ssh_port:-22}" "${DETECTED_OS}"

if ! _prov_is_virgin && [ -n "${_vm_ip}" ]; then
	_boot_flags="$(_prov_to_boot_flags)"
	# shellcheck disable=SC2086
	sh "${_setup_root}/common/vm/bootstrap.sh" "${_guest_id}" "${_vm_user}" "${_vm_ip}" --port "${_ssh_port}" ${_boot_flags}
elif _prov_is_virgin; then _ui_info "Modo virgin: VM '${_vm_name}' criada sem alterações adicionais."
else _ui_warn "IP de '${_vm_name}' não resolvido; bootstrap ignorado. Execute '${_guest_id} bootstrap' quando a VM estiver online."; [ "${_req_distro}" = "rocky" ] && _setup_warn_x86_64_v3 "Rocky Linux"
fi

_cleanup_vm_cache
trap - EXIT INT TERM
_ui_ok "VM '${_vm_name}' (${_guest_id}) pronta para uso!"
