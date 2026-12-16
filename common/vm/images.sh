#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Official Cloud & VM Image Downloader & Verifier
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

_dry_run=0; _guest=""; _dest_dir=""; _req_ver=""; _req_fs="ufs"; _req_distro="debian"; _verify=1
_fmt="qcow2"
{ [ "${DETECTED_OS}" = "freebsd" ] || [ "${DETECTED_OS}" = "illumos" ]; } && _fmt="raw"

while [ "$#" -gt 0 ]; do
	case "$1" in
		-n|--dry-run) _dry_run=1; shift ;;
		-o|--output)  [ "$#" -ge 2 ] || { _ui_err "Opção -o requer diretório."; exit 1; }; _dest_dir="$2"; shift 2 ;;
		-f|--format)  [ "$#" -ge 2 ] || { _ui_err "Opção -f requer raw ou qcow2."; exit 1; }; _fmt="$2"; shift 2 ;;
		--version)    [ "$#" -ge 2 ] || { _ui_err "Opção --version requer versão."; exit 1; }; _req_ver="$2"; shift 2 ;;
		--fs)         [ "$#" -ge 2 ] || { _ui_err "Opção --fs requer ufs ou zfs."; exit 1; }; _req_fs="$2"; shift 2 ;;
		--distro)     [ "$#" -ge 2 ] || { _ui_err "Opção --distro requer debian ou rocky."; exit 1; }; _req_distro="$2"; shift 2 ;;
		--no-verify)  _verify=0; shift ;;
		-h|--help)
			cat <<- 'EOF'
				Uso: images.sh [-n|--dry-run] [-o DIR] [-f raw|qcow2] [--version VER] [--fs ufs|zfs] [--distro debian|rocky] [--no-verify] <lx|fb|ob|nb|ix>
			EOF
			exit 0
			;;
		-*) _ui_err "Opção desconhecida: $1"; exit 1 ;;
		*)  _guest="$1"; shift ;;
	esac
done

[ -n "${_guest}" ] || { _ui_err "Informe o guest: lx, fb, ob, nb ou ix."; exit 1; }
case "${_req_fs}" in ufs|zfs) ;; *) _ui_err "Filesystem inválido '${_req_fs}' (use ufs ou zfs)."; exit 1 ;; esac
[ -n "${_dest_dir}" ] || _dest_dir="$(_vm_image_cache_dir)"
_arch="$(_vm_host_arch)"
_fetch_regex() { curl -sL --connect-timeout 10 --retry 3 --retry-delay 1 "$1" 2> "/dev/null" | grep -oE "$2" | sort -V | tail -n 1 || true; }

_verify_checksum() {
	_vc_file="$1"; _vc_name="$2"; _vc_chk="$3"; _vc_alt="$4"; _vc_alg="$5"
	[ "${_verify}" -eq 1 ] && [ -n "${_vc_chk}" ] || return 0
	_sum="$(curl -sL --connect-timeout 10 "${_vc_chk}" 2> "/dev/null" | awk -v f="${_vc_name}" 'NF == 1 && length($1) >= 64 { print $1; exit } $NF == f || $0 ~ ("\\(" f "\\)") { for (i=1;i<=NF;i++) if (length($i)>=64) { print $i; exit } }' || true)"
	if [ -z "${_sum}" ] && [ -n "${_vc_alt}" ]; then
		_sum="$(curl -sL --connect-timeout 10 "${_vc_alt}" 2> "/dev/null" | awk -v f="${_vc_name}" 'NF == 1 && length($1) >= 64 { print $1; exit } $NF == f || $0 ~ ("\\(" f "\\)") { for (i=1;i<=NF;i++) if (length($i)>=64) { print $i; exit } }' || true)"
	fi
	[ -n "${_sum}" ] || { _ui_err "Não foi possível obter o checksum ${_vc_alg} oficial para ${_vc_name} (use --no-verify)." >&2; return 1; }
	if command -v "${_vc_alg}sum" > "/dev/null" 2>&1; then
		echo "${_sum}  ${_vc_file}" | "${_vc_alg}sum" -c - > "/dev/null" 2>&1 || { _ui_err "Checksum ${_vc_alg} inválido para ${_vc_name}!"; return 1; }
	elif command -v "${_vc_alg}" > "/dev/null" 2>&1; then
		[ "$("${_vc_alg}" -q "${_vc_file}" 2> "/dev/null" || true)" = "${_sum}" ] || { _ui_err "Checksum ${_vc_alg} inválido para ${_vc_name}!"; return 1; }
	else
		_ui_err "Utilitário de verificação ${_vc_alg}sum/${_vc_alg} não encontrado (use --no-verify)." >&2
		return 1
	fi
	_ui_ok "Checksum ${_vc_alg} validado (${_vc_name})!" >&2
}

_resolve_vm_image() {
	_img_name=""; _local_name=""; _img_url=""; _chk_url=""; _alt_url=""; _alt_chk_url=""; _alg="sha256"
	_extra_name=""; _extra_local=""; _extra_url=""
	case "$1" in
		lx)
			if [ "${_req_distro}" = "rocky" ]; then
				[ -z "${_req_ver}" ] && _setup_warn_x86_64_v3 "Rocky Linux"
				_rver="${_req_ver}"
				if [ -z "${_rver}" ]; then
					_rver="$(curl -sL --connect-timeout 10 "https://dl.rockylinux.org/pub/rocky/" 2> "/dev/null" | sed -n 's/.*href="\([0-9][0-9]*\)\/".*/\1/p' | sort -V | tail -n 1 || true)"
					[ -n "${_rver}" ] || { _ui_err "Falha ao resolver dinamicamente a versão oficial do Rocky Linux (use --version)." >&2; exit 1; }
				fi
				_rarch="x86_64"
				[ "${_arch}" = "arm64" ] && _rarch="aarch64"
				_base="https://dl.rockylinux.org/pub/rocky/${_rver}/images/${_rarch}"
				_img_name="Rocky-${_rver}-GenericCloud-Base.latest.${_rarch}.qcow2"
				_img_url="${_base}/${_img_name}"
				_chk_url="${_base}/CHECKSUM"
			else
				_suite="${_req_ver}"
				if [ -z "${_suite}" ]; then
					_suite="$(curl -sL --connect-timeout 10 "https://deb.debian.org/debian/dists/stable/Release" 2> "/dev/null" | awk '/^Codename:/ { print $2; exit }' || true)"
					[ -n "${_suite}" ] || { _ui_err "Falha ao resolver dinamicamente a release stable do Debian (use --version)." >&2; exit 1; }
				fi
				_base="https://cloud.debian.org/images/cloud/${_suite}/latest"
				_img_name="$(_fetch_regex "${_base}/" "debian-[0-9]+-generic-${_arch}\.${_fmt}")"
				[ -n "${_img_name}" ] || { _ui_err "Falha ao resolver dinamicamente a imagem oficial Debian (${_suite}/${_arch}.${_fmt})." >&2; exit 1; }
				_img_url="${_base}/${_img_name}"
				_chk_url="${_base}/SHA512SUMS"
				_alg="sha512"
			fi
			;;
		fb)
			_rel_base="https://download.freebsd.org/releases/VM-IMAGES"
			_ver="${_req_ver}"
			if [ -z "${_ver}" ]; then
				_ver="$(curl -sL --connect-timeout 10 "${_rel_base}/" 2> "/dev/null" | sed -n 's/.*href="\([0-9][0-9]*\.[0-9][0-9]*-RELEASE\)\/".*/\1/p' | sort -V | tail -n 1 || true)"
				[ -n "${_ver}" ] || { _ui_err "Falha ao resolver dinamicamente a versão oficial do FreeBSD (use --version)." >&2; exit 1; }
			fi
			case "${_ver}" in *-RELEASE) ;; *) _ver="${_ver}-RELEASE" ;; esac
			_fb_arch="${_arch}"
			[ "${_arch}" = "arm64" ] && _fb_arch="aarch64"
			_dir_url="${_rel_base}/${_ver}/${_fb_arch}/Latest"
			_img_name="FreeBSD-${_ver}-${_fb_arch}-BASIC-CLOUDINIT-${_req_fs}.${_fmt}.xz"
			_img_url="${_dir_url}/${_img_name}"
			_chk_url="${_dir_url}/CHECKSUM.SHA256"
			;;
		ob)
			_m="https://cdn.openbsd.org/pub/OpenBSD"
			_ob_arch="${_arch}"
			_efi="BOOTX64.EFI"
			[ "${_ob_arch}" = "arm64" ] && _efi="BOOTAA64.EFI"
			_ver="${_req_ver}"
			if [ -z "${_ver}" ]; then
				for _c in $(curl -sL --connect-timeout 10 "${_m}/" 2> "/dev/null" | grep -oE '[0-9]+\.[0-9]+' | sort -V -r | uniq); do
					if [ -n "$(_fetch_regex "${_m}/${_c}/${_ob_arch}/" 'bsd\.rd')" ]; then _ver="${_c}"; break; fi
				done
				[ -n "${_ver}" ] || { _ui_err "Falha ao resolver dinamicamente a versão oficial do OpenBSD (use --version)." >&2; exit 1; }
			fi
			_img_name="bsd.rd"
			_local_name="openbsd-${_ver}-${_ob_arch}-bsd.rd"
			_img_url="${_m}/${_ver}/${_ob_arch}/bsd.rd"
			_chk_url="${_m}/${_ver}/${_ob_arch}/SHA256"
			_extra_name="${_efi}"
			_extra_local="openbsd-${_ver}-${_ob_arch}-${_efi}"
			_extra_url="${_m}/${_ver}/${_ob_arch}/${_efi}"
			;;
		nb)
			_m="https://cdn.netbsd.org/pub/NetBSD/images"
			_ver="${_req_ver}"
			if [ -z "${_ver}" ]; then
				_ver="$(curl -sL --connect-timeout 10 "${_m}/" 2> "/dev/null" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | sort -V | tail -n 1 || true)"
				[ -n "${_ver}" ] || _ver="$(curl -sL --connect-timeout 10 "https://ftp.netbsd.org/pub/NetBSD/images/" 2> "/dev/null" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | sort -V | tail -n 1 || true)"
				[ -n "${_ver}" ] || { _ui_err "Falha ao resolver dinamicamente a versão oficial do NetBSD (use --version)." >&2; exit 1; }
			fi
			_nb_arch="${_arch}"
			[ "${_arch}" = "arm64" ] && _nb_arch="evbarm-aarch64"
			_img_name="NetBSD-${_ver}-${_nb_arch}-live.img.gz"
			_img_url="${_m}/${_ver}/${_img_name}"
			_chk_url="${_m}/${_ver}/SHA512"
			_alt_url="https://ftp.netbsd.org/pub/NetBSD/images/${_ver}/${_img_name}"
			_alt_chk_url="https://ftp.netbsd.org/pub/NetBSD/images/${_ver}/SHA512"
			_alg="sha512"
			;;
		ix)
			_m="https://downloads.omnios.org/media/stable"
			[ -n "${_req_ver}" ] && _m="https://downloads.omnios.org/media/${_req_ver}"
			if [ "${_fmt}" = "qcow2" ]; then
				_il_name="$(_fetch_regex "${_m}/" 'omnios-r[0-9]+[a-z]*\.cloud\.qcow2')"
			else
				_il_name="$(_fetch_regex "${_m}/" 'omnios-r[0-9]+[a-z]*\.cloud\.raw\.zst')"
				[ -n "${_il_name}" ] || _il_name="$(_fetch_regex "${_m}/" 'omnios-r[0-9]+[a-z]*\.bhyve\.zst')"
			fi
			[ -n "${_il_name}" ] || { _ui_err "Falha ao resolver dinamicamente a imagem oficial do OmniOS em ${_m}." >&2; exit 1; }
			_img_name="${_il_name}"
			_img_url="${_m}/${_img_name}"
			_chk_url="${_m}/${_img_name}.sha256"
			;;
		*)
			_ui_err "Guest desconhecido: $1 (use lx, fb, ob, nb ou ix)."
			exit 1
			;;
	esac
	[ -n "${_local_name}" ] || _local_name="${_img_name}"
}

_resolve_vm_image "${_guest}"
_final_name="${_local_name%.xz}"
_final_name="${_final_name%.gz}"
_final_name="${_final_name%.zst}"
_final_path="${_dest_dir}/${_final_name}"
_dl_path="${_dest_dir}/${_local_name}"
_extra_path=""
[ -n "${_extra_local}" ] && _extra_path="${_dest_dir}/${_extra_local}"

if [ "${_dry_run}" -eq 1 ]; then
	_ui_step "Dry-run imagem '${_guest}' (${_arch}, fs=${_req_fs}): ${_img_url}"
	if curl -sLI "${_img_url}" 2> "/dev/null" | grep -qE "HTTP/[0-9.]+ (200|301|302)"; then
		_ui_ok "Imagem oficial verificada: ${_final_path}"
	else
		_ui_warn "Sem conectividade para validar URL remota; destino previsto: ${_final_path}"
	fi
	exit 0
fi

mkdir -p "${_dest_dir}"
if [ -f "${_final_path}" ] && { [ -z "${_extra_path}" ] || [ -f "${_extra_path}" ]; }; then
	printf '%s\n' "${_final_path}"
	exit 0
fi

_part_path="${_dl_path}.part"
trap 'rm -f "${_part_path}"; [ -n "${_extra_path}" ] && rm -f "${_extra_path}.part"; rmdir "${_dest_dir}" 2> "/dev/null" || true' EXIT INT TERM

if [ ! -f "${_final_path}" ]; then
	_ui_step "Baixando imagem oficial '${_guest}' (${_local_name})..." >&2
	if ! curl -fL --http2 --connect-timeout 15 --speed-limit 10240 --speed-time 30 --retry 3 --retry-delay 2 -C - -o "${_part_path}" "${_img_url}"; then
		if [ -n "${_alt_url}" ]; then
			rm -f "${_part_path}"
			curl -fL --http2 --connect-timeout 15 --speed-limit 10240 --speed-time 30 --retry 3 --retry-delay 2 -C - -o "${_part_path}" "${_alt_url}"
		else
			exit 1
		fi
	fi
	_verify_checksum "${_part_path}" "${_img_name}" "${_chk_url}" "${_alt_chk_url}" "${_alg}" || exit 1
	mv -f "${_part_path}" "${_dl_path}"
fi

if [ -n "${_extra_path}" ] && [ ! -f "${_extra_path}" ]; then
	_ui_step "Baixando bootloader UEFI oficial '${_guest}' (${_extra_name})..." >&2
	curl -fL --http2 --connect-timeout 15 --retry 3 --retry-delay 2 -o "${_extra_path}.part" "${_extra_url}"
	_verify_checksum "${_extra_path}.part" "${_extra_name}" "${_chk_url}" "" "${_alg}" || exit 1
	mv -f "${_extra_path}.part" "${_extra_path}"
fi

trap - EXIT INT TERM

case "${_dl_path}" in
	*.xz)  [ -f "${_dl_path}" ] && unxz -T0 -f "${_dl_path}" ;;
	*.gz)
		if [ -f "${_dl_path}" ]; then
			if command -v pigz > "/dev/null" 2>&1; then pigz -df "${_dl_path}"
			else gzip -df "${_dl_path}"
			fi
		fi
		;;
	*.zst)
		if [ -f "${_dl_path}" ]; then
			if command -v zstd > "/dev/null" 2>&1; then zstd -T0 -df --rm "${_dl_path}"
			elif command -v unzstd > "/dev/null" 2>&1; then unzstd -f --rm "${_dl_path}"
			else _ui_err "zstd não encontrado para extrair ${_dl_path}." >&2; exit 1
			fi
		fi
		;;
esac

_ui_ok "Imagem pronta em: ${_final_path}" >&2
printf '%s\n' "${_final_path}"
