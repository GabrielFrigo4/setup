#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Google Antigravity App (AppImage XDG + Auto-Update)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"

_app_dir="${HOME}/.local/opt/antigravity-app"
_app_img="${_app_dir}/Antigravity.AppImage"
_icon_dir="${HOME}/.local/share/icons/hicolor/512x512/apps"
_icon_dst="${_icon_dir}/antigravity-app.png"
_apps_dir="${HOME}/.local/share/applications"
_desktop_dst="${_apps_dir}/antigravity-app.desktop"
_bin_dir="${HOME}/.local/bin"
_bin_link="${_bin_dir}/antigravity-app"

_arch_raw="$(uname -m)"
case "${_arch_raw}" in
	x86_64|amd64) _ag_arch="linux-x64" ;;
	aarch64|arm64) _ag_arch="linux-arm64" ;;
	*)
		_ui_err "Arquitetura não suportada para Antigravity AppImage: ${_arch_raw}"
		exit 1
		;;
esac

_ui_step "Configurando Google Antigravity App (AppImage XDG)..."

mkdir -p "${_app_dir}" "${_icon_dir}" "${_apps_dir}" "${_bin_dir}"

if [ ! -x "${_app_img}" ]; then
	_dl_info="$(python3 - "${_ag_arch}" << 'PYEOF'
import json, sys, urllib.request
arch = sys.argv[1]
req = urllib.request.Request(
    "https://antigravity.google/api/releases.json",
    headers={"User-Agent": "setup-antigravity-app/1.0"},
)
with urllib.request.urlopen(req, timeout=15) as r:
    data = json.load(r)
hub = (data.get("latest") or {}).get("hub") or {}
ver = str(hub.get("version") or "").strip()
build = str(hub.get("build") or "").strip()
url = ""
for key in ("downloads", "files", "artifacts"):
    block = hub.get(key)
    if isinstance(block, dict):
        entry = block.get(arch) or block.get("linux")
        if isinstance(entry, dict):
            url = str(entry.get("appimage") or entry.get("AppImage") or "")
        elif isinstance(entry, str) and entry.endswith(".AppImage"):
            url = entry
if not url and ver and build:
    url = f"https://storage.googleapis.com/antigravity-public/antigravity-hub/{ver}-{build}/{arch}/Antigravity.AppImage"
if not url:
    sys.exit(1)
print(ver)
print(url)
PYEOF
	)" || {
		_ui_err "Não foi possível resolver a URL oficial do Antigravity AppImage via releases.json."
		exit 1
	}
	_ag_ver="$(printf '%s\n' "${_dl_info}" | sed -n '1p')"
	_ag_url="$(printf '%s\n' "${_dl_info}" | sed -n '2p')"
	_tmp_img="${_app_img}.tmp.$$"
	trap 'rm -f "${_tmp_img}"' EXIT HUP INT TERM
	_ui_step "Baixando Antigravity App (${_ag_ver:-latest}, ${_ag_arch})..."
	curl -fSL "${_ag_url}" -o "${_tmp_img}"
	chmod 0755 "${_tmp_img}"
	mv -f "${_tmp_img}" "${_app_img}"
	trap - EXIT HUP INT TERM
else
	_ui_ok "Antigravity.AppImage já presente em ${_app_img} (auto-update integrado)."
fi

if [ ! -f "${_icon_dst}" ]; then
	_ext_tmp="$(mktemp -d 2> "/dev/null" || printf '%s/ag-icon.%s' "${TMPDIR:-/tmp}" "$$")"
	trap 'rm -rf "${_ext_tmp}"' EXIT HUP INT TERM
	(
		cd "${_ext_tmp}"
		"${_app_img}" --appimage-extract 'usr/share/icons/hicolor/512x512/apps/antigravity-app.png' > "/dev/null" 2>&1 || true
	)
	if [ -f "${_ext_tmp}/squashfs-root/usr/share/icons/hicolor/512x512/apps/antigravity-app.png" ]; then
		install -m 0644 "${_ext_tmp}/squashfs-root/usr/share/icons/hicolor/512x512/apps/antigravity-app.png" "${_icon_dst}"
	fi
	rm -rf "${_ext_tmp}"
	trap - EXIT HUP INT TERM
fi

ln -sfn "${_app_img}" "${_bin_link}"

cat > "${_desktop_dst}" << EOF
[Desktop Entry]
Name=Antigravity App
Exec=${_app_img} --no-sandbox %U
Terminal=false
Type=Application
Icon=antigravity-app
StartupWMClass=antigravity-app
GenericName=Agentic Desktop Application
Comment=Antigravity - Agentic Desktop Application
MimeType=x-scheme-handler/antigravity;
Categories=Development;
EOF
chmod 0644 "${_desktop_dst}"

if command -v desktop-file-validate > "/dev/null" 2>&1; then
	desktop-file-validate "${_desktop_dst}"
fi
if command -v update-desktop-database > "/dev/null" 2>&1; then
	update-desktop-database "${_apps_dir}" > "/dev/null" 2>&1 || true
fi
if command -v gtk-update-icon-cache > "/dev/null" 2>&1; then
	gtk-update-icon-cache -f -t "${HOME}/.local/share/icons/hicolor" > "/dev/null" 2>&1 || true
fi

_ui_ok "Antigravity App integrado em ${_app_img} (comando: antigravity-app)."
