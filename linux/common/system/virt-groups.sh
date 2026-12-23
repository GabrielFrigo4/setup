#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Linux Virtualization Groups (libvirt/kvm) & Polkit
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando grupos de virtualização (libvirt/kvm) e Polkit..."

TARGET_USER="${DOAS_USER:-${SUDO_USER:-$(id -un)}}"

for _grp in libvirt kvm; do
	if getent group "${_grp}" > "/dev/null" 2>&1; then
		${ELEVATE} usermod --append --groups "${_grp}" "${TARGET_USER}" 2> "/dev/null" || true
	fi
done

_polkit_dir="/etc/polkit-1/rules.d"
_polkit_rule="${_polkit_dir}/50-libvirt.rules"
if [ -d "${_polkit_dir}" ] && [ ! -f "${_polkit_rule}" ]; then
	cat <<- 'EOF' | ${ELEVATE} tee "${_polkit_rule}" > "/dev/null"
		polkit.addRule(function(action, subject) {
		    if (action.id === "org.libvirt.unix.manage" && subject.isInGroup("libvirt")) {
		        return polkit.Result.YES;
		    }
		});
	EOF
	${ELEVATE} chmod 0644 "${_polkit_rule}" 2> "/dev/null" || true
fi

_ui_ok "Grupos libvirt/kvm e regra Polkit configurados para '${TARGET_USER}'!"
