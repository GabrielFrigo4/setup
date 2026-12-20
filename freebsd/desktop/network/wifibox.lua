#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: Wifibox Driver Guest Configuration (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local fbsd = req_opt("fbsd")
local hash_mod = req_opt("hash")
local linker = req_opt("freebsd.sys.linker")
local stat_mod = req_opt("posix.sys.stat")
local unistd = req_opt("posix.unistd")

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then return "" end
	local out = p:read("*a") or ""
	p:close()
	return out:match("^%s*(.-)%s*$") or ""
end

local function is_root()
	if unistd and type(unistd.geteuid) == "function" then return unistd.geteuid() == 0 end
	return capture("id -u"):match("%d+") == "0"
end

local function detect_elevate_cmd()
	if is_root() then return nil end
	local e = os.getenv("ELEVATE")
	if e and e ~= "" then return e end
	if os.execute("command -v doas >/dev/null 2>&1") then return "doas" end
	if os.execute("command -v sudo >/dev/null 2>&1") then return "sudo" end
	return nil
end

local ELEV_BIN = detect_elevate_cmd()

local function exec_argv(argv)
	local full = {}
	if ELEV_BIN then full[1] = ELEV_BIN end
	for i = 1, #argv do full[#full + 1] = argv[i] end
	if fbsd and type(fbsd.exec) == "function" then
		local ok, rc = pcall(fbsd.exec, full)
		if ok then return rc == 0 or rc == true end
	end
	local parts = {}
	for i = 1, #full do parts[i] = q(full[i]) end
	return os.execute(table.concat(parts, " ") .. " >/dev/null 2>&1") and true or false
end

local function exists(path)
	if stat_mod and type(stat_mod.stat) == "function" then return stat_mod.stat(path) ~= nil end
	local f = io.open(path, "r")
	if f then f:close(); return true end
	return false
end

local function read_all(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local data = f:read("*a")
	f:close()
	return data
end

local function digest(data)
	if hash_mod and type(hash_mod.sha256) == "function" then
		local ok, h = pcall(hash_mod.sha256, data)
		if ok and h then return h end
	end
	return data
end

local function write_if_changed(path, content, mode)
	local cur = read_all(path)
	if cur ~= nil and digest(cur) == digest(content) then return false end
	local tmp = "/tmp/wifibox_cfg." .. tostring(os.time())
	local f = io.open(tmp, "wb")
	if not f then return false end
	f:write(content); f:close()
	exec_argv({ "install", "-m", mode or "0644", tmp, path })
	os.remove(tmp)
	return true
end

local function kld_loaded(mod_name)
	if linker and type(linker.find) == "function" then
		local ok, id = pcall(linker.find, mod_name)
		if ok and id then return true end
		local ok2, id2 = pcall(linker.find, mod_name .. ".ko")
		if ok2 and id2 then return true end
		return false
	end
	return os.execute("kldstat -q -m " .. q(mod_name) .. " >/dev/null 2>&1") and true or false
end

local function sysrc_add_tok(key, val)
	local cur = " " .. capture("sysrc -qn " .. q(key)) .. " "
	if not cur:find(" " .. val .. " ", 1, true) then
		exec_argv({ "sysrc", key .. "+=" .. val })
	end
end

local function patch_lines(path, mode, transform)
	local raw = read_all(path)
	if not raw then return end
	local out = {}
	for ln in (raw .. "\n"):gmatch("(.-)\n") do
		out[#out + 1] = transform(ln)
	end
	if #out > 0 and out[#out] == "" and raw:sub(-1) == "\n" then out[#out] = nil end
	write_if_changed(path, table.concat(out, "\n") .. "\n", mode)
end

local function main(argv)
	local a1 = argv[1] or ""
	if a1 == "--help" or a1 == "-h" then
		io.write("Uso: wifibox.lua [--probe] [PASSTHRU_PCI] [BLOCK_MOD]\nConfigura guest Wifibox com probe kld (freebsd.sys.linker) e patch via hash.\n")
		return 0
	end
	if a1 == "--probe" then
		io.write(string.format("vmm=%s nmdm=%s\n", tostring(kld_loaded("vmm")), tostring(kld_loaded("nmdm"))))
		return 0
	end

	local passthru_pci = a1
	local block_mod = argv[2] or ""
	local subnet = os.getenv("WIFIBOX_SUBNET") or "10.254.0"
	local wb_dir = "/usr/local/etc/wifibox"

	io.write(string.format("==> Configurando subsistema Wifibox (%s.0/24) (flua)...\n", subnet))
	if not (os.execute("pkg info -e wifibox >/dev/null 2>&1") and os.execute("pkg info -e wifibox-alpine >/dev/null 2>&1")) then
		if not exec_argv({ "pkg", "install", "-y", "net/wifibox", "net/wifibox-alpine" }) then
			io.stderr:write("  ERRO Falha ao instalar net/wifibox e net/wifibox-alpine.\n")
			return 1
		end
	end

	if passthru_pci == "" then
		local pci_out = capture("pciconf -l")
		for ln in (pci_out .. "\n"):gmatch("(.-)\n") do
			if ln:find("class=0x0280", 1, true) then
				local bdf = ln:match("@pci%d*:(%d+:%d+:%d+):")
				if bdf then passthru_pci = bdf:gsub(":", "/"); break end
			end
		end
	end
	if block_mod == "" then
		local wlan_dev = capture("sysctl -n net.wlan.devices"):match("(%S+)") or ""
		if wlan_dev ~= "" then block_mod = "if_" .. wlan_dev:gsub("%d+$", "") end
	end

	for _, rel in ipairs({ "bhyve.conf", "core.conf", "appliance/interfaces.conf", "appliance/udhcpd.conf", "appliance/uds_passthru.conf" }) do
		local dst = wb_dir .. "/" .. rel
		if not exists(dst) and exists(dst .. ".sample") then
			exec_argv({ "cp", dst .. ".sample", dst })
		end
	end

	if passthru_pci ~= "" then
		patch_lines(wb_dir .. "/bhyve.conf", "0644", function(ln)
			if ln:match("^passthru=") then return "passthru=" .. passthru_pci end
			return ln
		end)
	end
	patch_lines(wb_dir .. "/appliance/interfaces.conf", "0640", function(ln)
		return (ln:gsub("^(%s*address%s+)%d+%.%d+%.%d+%.(%d+)", "%1" .. subnet .. ".%2"))
	end)
	patch_lines(wb_dir .. "/appliance/udhcpd.conf", "0640", function(ln)
		local r = ln:gsub("^(%s*start%s+)%d+%.%d+%.%d+%.(%d+)", "%1" .. subnet .. ".%2")
		r = r:gsub("^(%s*end%s+)%d+%.%d+%.%d+%.(%d+)", "%1" .. subnet .. ".%2")
		r = r:gsub("^(%s*opt%s+router%s+)%d+%.%d+%.%d+%.(%d+)", "%1" .. subnet .. ".%2")
		if r:match("^%s*opt%s+dns%s") then return "opt dns 1.1.1.1 9.9.9.9 %%DNS%%" end
		if r:match("^%s*opt%s+domain%s+%%%%DOMAIN%%%%") then return "#opt domain %%DOMAIN%%" end
		if r:match("^%s*opt%s+lease%s") then return "opt lease 600" end
		return r
	end)
	patch_lines(wb_dir .. "/appliance/uds_passthru.conf", "0640", function(ln)
		return (ln:gsub("^(network=)%d+%.%d+%.%d+%.(%d+)", "%1" .. subnet .. ".%2"))
	end)

	local wb_wpa = wb_dir .. "/wpa_supplicant/wpa_supplicant.conf"
	if not exists(wb_wpa) then
		exec_argv({ "mkdir", "-p", wb_dir .. "/wpa_supplicant" })
		if exists("/etc/wpa_supplicant.conf") then
			exec_argv({ "cp", "/etc/wpa_supplicant.conf", wb_wpa })
			exec_argv({ "chmod", "0600", wb_wpa })
		else
			write_if_changed(wb_wpa, "ctrl_interface=/var/run/wpa_supplicant\nctrl_interface_group=wheel\nupdate_config=1\n", "0600")
		end
	end

	sysrc_add_tok("kld_list", "vmm")
	sysrc_add_tok("kld_list", "nmdm")
	if block_mod ~= "" then sysrc_add_tok("devmatch_blocklist", block_mod) end
	local if_mode = capture("sysrc -qn net_isolation_enable") == "YES" and "up" or "DHCP"
	exec_argv({
		"sysrc",
		'wifibox_enable="YES"', 'devmatch_enable="YES"',
		'ifconfig_wifibox0="' .. if_mode .. '"',
		'ifconfig_wifibox0_ipv6="inet6 auto_linklocal"',
		'background_dhclient="YES"',
	})
	io.write(string.format("  OK Wifibox configurado (%s, %s.0/24; vmm=%s, nmdm=%s)!\n",
		passthru_pci ~= "" and passthru_pci or "sem-pci", subnet, tostring(kld_loaded("vmm")), tostring(kld_loaded("nmdm"))))
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
