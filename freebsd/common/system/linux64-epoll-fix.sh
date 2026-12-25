#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: FreeBSD linux64.ko epoll Fix (PR 300076)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_dry_run="${SETUP_DRY_RUN:-0}"

if [ "$(uname -s 2> "/dev/null" || true)" != "FreeBSD" ]; then
	_ui_info "linux64-epoll-fix: ignorado fora do FreeBSD."
	exit 0
fi

if [ "$(sysctl -n security.jail.jailed 2> "/dev/null" || echo 0)" = "1" ]; then
	_ui_info "linux64-epoll-fix: ignorado dentro de Jail (deve rodar no host)."
	exit 0
fi

_kver="$(uname -K 2> "/dev/null" || echo 0)"
case "${_kver}" in
	''|*[!0-9]*) _kver=0 ;;
esac
if [ "${_kver}" -lt 1500000 ] || [ "${_kver}" -ge 1503000 ]; then
	_ui_ok "linux64-epoll-fix: kernel ${_kver} não afetado pelo PR 300076 (no-op)."
	exit 0
fi

_mod_dst="/boot/modules/linux64.ko"
_loader_local="/boot/loader.conf.local"
if [ -f "${_mod_dst}" ] && grep -q 'linux64_name="/boot/modules/linux64.ko"' "${_loader_local}" 2> "/dev/null"; then
	_ui_ok "linux64-epoll-fix: ${_mod_dst} já instalado e configurado em ${_loader_local}."
	exit 0
fi

_rel_raw="$(freebsd-version -k 2> "/dev/null" || true)"
_rel_mm="$(printf '%s' "${_rel_raw}" | cut -d- -f1)"
_branch="releng/${_rel_mm}"

if [ "${_dry_run}" = "1" ]; then
	_ui_ok "[DRY-RUN] Criaria BE ZFS, clonaria ${_branch} se ausente, aplicaria PR 300076, compilaria linux64.ko e instalaria em ${_mod_dst}."
	exit 0
fi

if command -v bectl > "/dev/null" 2>&1; then
	_be_name="pre-linux64-patch-$(date +%Y%m%d-%H%M)"
	_ui_step "Criando Boot Environment ZFS de segurança: ${_be_name}..."
	${ELEVATE} bectl create "${_be_name}" || _ui_warn "Não foi possível criar BE '${_be_name}'."
fi

_src_file="/usr/src/sys/compat/linux/linux_event.c"
if [ ! -f "${_src_file}" ]; then
	_ui_step "Baixando /usr/src (${_branch}, --depth 1)..."
	${ELEVATE} git clone --depth 1 --branch "${_branch}" "https://git.freebsd.org/src.git" /usr/src
fi

if grep -q 'DTYPE_INOTIFY' "${_src_file}" 2> "/dev/null"; then
	_ui_ok "linux64-epoll-fix: fix já presente em ${_src_file} (no-op)."
	exit 0
fi

_ui_step "Aplicando patch mínimo PR 300076 em ${_src_file}..."
${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 -B - "${_src_file}" << 'PY'
import sys
from pathlib import Path

src_path = Path(sys.argv[1])
text = src_path.read_text(encoding="utf-8")

repls = [
    (
        "static int\tepoll_to_kevent(struct thread *td, int fd,\n",
        "static int\tepoll_to_kevent(struct thread *td, struct file *fp, int fd,\n",
    ),
    (
        "epoll_to_kevent(struct thread *td, int fd, struct epoll_event *l_event,\n",
        "epoll_to_kevent(struct thread *td, struct file *fp, int fd,\n    struct epoll_event *l_event,\n",
    ),
    (
        "\tuint32_t levents = l_event->events;\n",
        "\tuint32_t levents = l_event->events;\n"
        "\tif (fp->f_type == DTYPE_INOTIFY || fp->f_type == DTYPE_TIMERFD ||\n"
        "\t    fp->f_type == DTYPE_KQUEUE)\n"
        "\t\tlevents &= ~LINUX_EPOLL_EVWR;\n",
    ),
    (
        "\t\terror = epoll_to_kevent(td, args->fd, &le, kev, &nchanges);\n",
        "\t\terror = epoll_to_kevent(td, fp, args->fd, &le, kev, &nchanges);\n",
    ),
]
for old, new in repls:
    if text.count(old) != 1:
        raise SystemExit(f"Padrão inesperado em linux_event.c: {old!r}")
    text = text.replace(old, new, 1)

src_path.write_text(text, encoding="utf-8")
PY

_hdrs="/tmp/kern-generic-hdrs"
trap 'rm -rf "${_hdrs}"' EXIT INT TERM
rm -rf "${_hdrs}"
mkdir -p "${_hdrs}"

_ui_step "Gerando headers KBI via config(8) e compilando linux64.ko..."
(cd /usr/src/sys/amd64/conf && ${ELEVATE} config -d "${_hdrs}" -s /usr/src/sys GENERIC)
${ELEVATE} make -C /usr/src/sys/modules/linux64 clean all KERNBUILDDIR="${_hdrs}" SYSDIR=/usr/src/sys

_built_ko="/usr/obj/usr/src/amd64.amd64/sys/modules/linux64/linux64.ko"
[ -f "${_built_ko}" ] || _built_ko="/usr/src/sys/modules/linux64/linux64.ko"

_ui_step "Instalando ${_mod_dst} e configurando ${_loader_local}..."
${ELEVATE} install -o root -g wheel -m 0555 "${_built_ko}" "${_mod_dst}"
${ELEVATE} kldxref /boot/modules
${ELEVATE} sysrc -f "${_loader_local}" linux64_load="YES" linux64_name="${_mod_dst}"

_ui_ok "Patch PR 300076 instalado em ${_mod_dst}; reinicie o host para ativar o módulo."
