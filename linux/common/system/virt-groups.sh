#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Linux Virtualization Groups (libvirt/kvm) & Polkit
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando grupos de virtualização (libvirt/kvm) e Polkit..."
_ensure_elevated

TARGET_USER="${TARGET_USER:-${DOAS_USER:-${SUDO_USER:-$(id -un)}}}"
_applied=""

for _grp in libvirt kvm; do
	if getent group "${_grp}" > "/dev/null" 2>&1; then
		if command -v usermod > "/dev/null" 2>&1; then
			${ELEVATE} usermod --append --groups "${_grp}" "${TARGET_USER}" 2> "/dev/null" || ${ELEVATE} usermod -aG "${_grp}" "${TARGET_USER}" 2> "/dev/null" || continue
		elif command -v addgroup > "/dev/null" 2>&1; then
			${ELEVATE} addgroup "${TARGET_USER}" "${_grp}" 2> "/dev/null" || continue
		fi
		_applied="${_applied:+${_applied}, }${_grp}"
	fi
done

_polkit_dir="/etc/polkit-1/rules.d"
_polkit_rule="${_polkit_dir}/50-libvirt.rules"
_rule_ok=0
if ${ELEVATE} test -d "${_polkit_dir}" 2> "/dev/null"; then
	if ${ELEVATE} test -f "${_polkit_rule}" 2> "/dev/null"; then
		_rule_ok=1
	elif getent group libvirt > "/dev/null" 2>&1; then
		cat <<- 'EOF' | ${ELEVATE} tee "${_polkit_rule}" > "/dev/null"
			polkit.addRule(function(action, subject) {
			    if (action.id === "org.libvirt.unix.manage" && subject.isInGroup("libvirt")) {
			        return polkit.Result.YES;
			    }
			});
		EOF
		${ELEVATE} chmod 0644 "${_polkit_rule}" 2> "/dev/null" || true
		command -v restorecon > "/dev/null" 2>&1 && ${ELEVATE} restorecon -F "${_polkit_rule}" > "/dev/null" 2>&1 || true
		_rule_ok=1
	fi
fi

if [ -n "${_applied}" ]; then
	_ui_ok "Grupos configurados (${_applied}) para '${TARGET_USER}' (Polkit=${_rule_ok})."
else
	_ui_warn "Nenhum grupo libvirt/kvm encontrado para configurar em '${TARGET_USER}'."
fi
