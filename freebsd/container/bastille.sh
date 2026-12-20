#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: BastilleBSD Jail Automation Manager
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in
	status|--json)
		exec /usr/libexec/flua "${_dir}/bastille-inspect.lua" "$@"
		;;
esac

_setup_root="$(cd "${_dir}/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando gerenciador BastilleBSD..."

${ELEVATE} pkg install -y sysutils/bastille

${ELEVATE} mkdir -p \
	"/usr/local/bastille/jails" \
	"/usr/local/bastille/templates" \
	"/usr/local/bastille/cache" \
	"/usr/local/bastille/releases"

${ELEVATE} chmod 0755 \
	"/usr/local/bastille" \
	"/usr/local/bastille/jails" \
	"/usr/local/bastille/templates" \
	"/usr/local/bastille/cache" \
	"/usr/local/bastille/releases" 2> "/dev/null" || true

if [ -f "/usr/local/etc/rc.d/bastille" ]; then
	${ELEVATE} sed -i '' -E \
		-e 's|[[:space:]]*2>[[:space:]]*\\"/dev/null\\"||g' \
		-e 's|find[[:space:]]+"?\$\{_jailsdir\}"?/\*[[:space:]]+-mindepth[[:space:]]+1[[:space:]]+-maxdepth[[:space:]]+1|find "${_jailsdir}" -mindepth 2 -maxdepth 2 2> "/dev/null"|g' \
		-e 's|find[[:space:]]+"?\$\{_jailsdir\}"?/\*([[:space:]]+-maxdepth[[:space:]]+0)?|find "${_jailsdir}" -mindepth 2 -maxdepth 2 2> "/dev/null"|g' \
		-e 's|find[[:space:]]+/usr/local/bastille/jails/\*([[:space:]]+-maxdepth[[:space:]]+0)?|find /usr/local/bastille/jails -mindepth 1 -maxdepth 1|g' \
		-e 's|find[[:space:]]+\$\{bastille_jailsdir\}/\*([[:space:]]+-maxdepth[[:space:]]+0)?|find ${bastille_jailsdir} -mindepth 1 -maxdepth 1|g' \
		-e 's|find[[:space:]]+"\$\{bastille_jailsdir\}"/\*([[:space:]]+-maxdepth[[:space:]]+0)?|find "${bastille_jailsdir}" -mindepth 1 -maxdepth 1|g' \
		-e 's|find[[:space:]]+"\$\{bastille_jailsdir\}/\*"([[:space:]]+-maxdepth[[:space:]]+0)?|find "${bastille_jailsdir}" -mindepth 1 -maxdepth 1|g' \
		-e 's|find[[:space:]]+\$\{jailsdir\}/\*([[:space:]]+-maxdepth[[:space:]]+0)?|find ${jailsdir} -mindepth 1 -maxdepth 1|g' \
		-e 's|find[[:space:]]+"\$\{jailsdir\}"/\*([[:space:]]+-maxdepth[[:space:]]+0)?|find "${jailsdir}" -mindepth 1 -maxdepth 1|g' \
		-e 's|find[[:space:]]+"\$\{jailsdir\}/\*"([[:space:]]+-maxdepth[[:space:]]+0)?|find "${jailsdir}" -mindepth 1 -maxdepth 1|g' \
		-e 's|-mindepth[[:space:]]+1[[:space:]]+-maxdepth[[:space:]]+1[[:space:]]+-maxdepth[[:space:]]+0|-mindepth 1 -maxdepth 1|g' \
		"/usr/local/etc/rc.d/bastille" 2> "/dev/null" || true
fi

${ELEVATE} sysrc bastille_enable="YES"
sysrc -q bastille_list 2> "/dev/null" || ${ELEVATE} sysrc bastille_list="" > "/dev/null" 2>&1 || true

_zpool="${ZFS_POOL:-$(zpool list -H -o name 2> "/dev/null" | head -n 1 || true)}"
if [ -n "${_zpool}" ] && [ -f "/usr/local/etc/bastille/bastille.conf" ]; then
	${ELEVATE} sysrc -f /usr/local/etc/bastille/bastille.conf \
		bastille_zfs_enable="YES" bastille_zfs_zpool="${_zpool}" > "/dev/null" 2>&1 || true
fi

_cloned="$(sysrc -n cloned_interfaces 2> "/dev/null" || true)"
case " ${_cloned} " in
	*" lo1 "*) ;;
	*)
		${ELEVATE} sysrc cloned_interfaces+="lo1" > "/dev/null" 2>&1 || true
		;;
esac

${ELEVATE} sysrc ifconfig_lo1_name="bastille0" > "/dev/null" 2>&1 || true

if [ -d "/usr/local/bastille/jails" ]; then
	${ELEVATE} service bastille start 2> "/dev/null" || true
fi

_ui_ok "Gerenciador BastilleBSD pronto para uso!"
