#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: FreeBSD Bhyve Virtualization & PF Hardening (flua)
-- ----------------------------------------------------------------

local function req_opt(name) local ok, mod = pcall(require, name); return ok and mod or nil end
local fbsd, hash_mod = req_opt("fbsd"), req_opt("hash")
local stat_mod, unistd = req_opt("posix.sys.stat"), req_opt("posix.unistd")
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then return "" end
	local out = p:read("*a") or ""; p:close()
	return out:match("^%s*(.-)%s*$") or ""
end

local function detect_elevate_cmd()
	if unistd and type(unistd.geteuid) == "function" and unistd.geteuid() == 0 then return nil end
	if capture("id -u"):match("%d+") == "0" then return nil end
	local e = os.getenv("ELEVATE")
	if e and e ~= "" then return e end
	if os.execute("command -v doas >/dev/null 2>&1") then return "doas" end
	if os.execute("command -v sudo >/dev/null 2>&1") then return "sudo" end
	return nil
end

local ELEV_BIN = detect_elevate_cmd()
local ELEVATE = ELEV_BIN and (ELEV_BIN .. " ") or ""

local function exec_argv(argv)
	local full = ELEV_BIN and { ELEV_BIN } or {}
	for i = 1, #argv do full[#full + 1] = argv[i] end
	if fbsd and type(fbsd.exec) == "function" then
		local ok, rc = pcall(fbsd.exec, full)
		if ok then return rc == 0 or rc == true end
	end
	local parts = {}
	for i = 1, #full do parts[i] = q(full[i]) end
	return os.execute(table.concat(parts, " ") .. " >/dev/null 2>&1") and true or false
end

local function read_all(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local data = f:read("*a"); f:close()
	return data
end

local function digest(data)
	if hash_mod and type(hash_mod.sha256) == "function" then
		local ok, h = pcall(hash_mod.sha256, data)
		if ok and h then return h end
	end
	return data
end

local function write_elev(path, content, append)
	if not append then
		local cur = read_all(path)
		if cur ~= nil and digest(cur) == digest(content) then return false end
	end
	os.execute(string.format("printf %%s %s | %stee %s%s >/dev/null", q(content), ELEVATE, append and "-a " or "", q(path)))
	return true
end

local function exists(path)
	if stat_mod and type(stat_mod.stat) == "function" then return stat_mod.stat(path) ~= nil end
	local f = io.open(path, "r")
	if f then f:close(); return true end
	return false
end

local function is_ignored_if(name)
	for _, pfx in ipairs({ "lo", "wlan", "wifibox", "ue", "vm-", "bastille", "pflog", "enc", "tap", "tun", "bridge", "epair", "cni-" }) do
		if name:sub(1, #pfx) == pfx then return true end
	end
	return false
end

local function detect_wired_if()
	local def = capture("route -n get default"):match("interface:%s+(%S+)") or ""
	if def ~= "" and not is_ignored_if(def) then return def end
	for iface in capture("ifconfig -l"):gmatch("%S+") do
		if not is_ignored_if(iface) then return iface end
	end
	return "re0"
end

local function detect_wifi_if()
	for iface in capture("ifconfig -l"):gmatch("%S+") do
		if iface:sub(1, 4) == "wlan" then return iface end
	end
	return "wlan0"
end

local function cidr_to_netmask(prefix)
	local p = tonumber(prefix) or 24
	if p < 0 or p > 32 then p = 24 end
	local m = p == 0 and 0 or ((0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF)
	return string.format("%d.%d.%d.%d", (m >> 24) & 255, (m >> 16) & 255, (m >> 8) & 255, m & 255)
end

local PF_BODY = [[
table <jails> persist
table <cni-nat> persist
table <bruteforce> persist
table <lan_nets> const { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, fc00::/7, fe80::/10 }

set block-policy drop
set state-policy if-bound
set skip on { lo0, bastille0 }
set reassemble yes
set syncookies adaptive (start 25%, end 12%)

nat-anchor "cni-rdr/*"
rdr-anchor "cni-rdr/*"
rdr-anchor "rdr/*"

match in all scrub (no-df random-id max-mss 1440)
match out on $wired_if   inet from { $vm_net, $jail_net, <jails>, <cni-nat> } to any nat-to ($wired_if:0)
match out on $wifi_if    inet from { $vm_net, $jail_net, <jails>, <cni-nat> } to any nat-to ($wifi_if:0)
match out on $wifibox_if inet from { $vm_net, $jail_net, <jails>, <cni-nat> } to any nat-to ($wifibox_if:0)
match out on $usb_if     inet from { $vm_net, $jail_net, <jails>, <cni-nat> } to any nat-to ($usb_if:0)

block in log all
block return in log on $wired_if from <lan_nets>
block return in log on $vm_if

block drop log quick from <bruteforce>
block drop in log quick on { $wired_if, $wifi_if, $wifibox_if, $usb_if } from { 127.0.0.0/8, ::1 }

pass quick on { $wired_if, $wifi_if, $wifibox_if, $usb_if } inet proto igmp allow-opts
pass out quick all

pass in quick inet proto udp from any port 67 to any port 68
pass in quick on $vm_if inet proto udp from any port 68 to any port 67
pass in quick inet proto icmp all
pass in quick inet6 proto ipv6-icmp all

block drop in log quick from urpf-failed

anchor "bastille/*"
anchor "dev/*"

pass in quick on $vm_if from $vm_net to ($vm_if)
pass in quick on { $vm_if, cni-podman0 } proto { tcp, udp } to any port 53
pass in quick on cni-podman0 from <cni-nat> to (cni-podman0:network)
block return in log quick on { $vm_if, cni-podman0 } to <lan_nets>
pass in quick on { $vm_if, cni-podman0 } all

pass in quick on { $wired_if, $wifi_if, $wifibox_if } proto { tcp, udp } from <lan_nets> to any port 1714:1764
pass in quick on { $wired_if, $wifi_if, $wifibox_if } proto udp from <lan_nets> to any port 5353
pass in quick on { $wired_if, $wifi_if, $wifibox_if } proto udp from <lan_nets> port 5353 to any
pass in quick on { $wired_if, $wifi_if, $wifibox_if } proto tcp from <lan_nets> to any port 22 keep state (max-src-conn 15, max-src-conn-rate 15/30, overload <bruteforce> flush global)
]]

local function main(argv)
	if argv[1] == "--help" or argv[1] == "-h" then
		io.write("Uso: bhyve.lua [--help]\nConfigura Bhyve, switch public, PF validado e NFS exports.\n")
		return 0
	end
	io.write("==> Configurando hipervisor Bhyve e rede virtual (flua)...\n")
	local zfs_pool = os.getenv("ZFS_POOL")
	if not zfs_pool or zfs_pool == "" then zfs_pool = capture("zpool list -H -o name"):match("([^\n]+)") or "zroot" end
	local wired_if, wifi_if = os.getenv("WIRED_IF") or detect_wired_if(), os.getenv("WIFI_IF") or detect_wifi_if()
	local vm_net, jail_net = os.getenv("VM_NET") or "192.168.8.0/24", os.getenv("JAIL_NET") or "192.168.10.0/24"
	local net_addr, cidr = vm_net:match("^([%d%.]+)/(%d+)$")
	local base_ip = (net_addr or "192.168.8.0"):match("^(%d+%.%d+%.%d+)%.%d+$") or "192.168.8"
	local vm_switch_addr = os.getenv("VM_SWITCH_ADDR") or (base_ip .. ".1/" .. (cidr or "24"))

	if not os.execute(ELEVATE .. "pkg install --yes sysutils/vm-bhyve sysutils/bhyve-firmware net/tigervnc-viewer") then
		io.stderr:write("  ERRO Falha ao instalar pacotes vm-bhyve/bhyve-firmware.\n"); return 1
	end
	for _, kv in ipairs({
		'vm_enable="YES"', 'vm_dir="zfs:' .. zfs_pool .. '/vm"', 'vm_list=""', 'gateway_enable="YES"',
		'pf_enable="YES"', 'pflog_enable="YES"', 'pf_rules="/etc/pf.conf"',
		'rpcbind_enable="YES"', 'nfs_server_enable="YES"', 'mountd_enable="YES"',
	}) do exec_argv({ "sysrc", kv }) end

	if not (read_all("/etc/sysctl.conf") or ""):find("net.link.bridge.pfil_member=0", 1, true) then
		write_elev("/etc/sysctl.conf", "net.link.bridge.pfil_member=0\nnet.link.bridge.pfil_bridge=0\n", true)
	end
	exec_argv({ "sysctl", "net.link.bridge.pfil_member=0" }); exec_argv({ "sysctl", "net.link.bridge.pfil_bridge=0" })
	exec_argv({ "zfs", "create", "-o", "mountpoint=/" .. zfs_pool .. "/vm", zfs_pool .. "/vm" })
	exec_argv({ "vm", "init" }); exec_argv({ "vm", "switch", "create", "public" })
	exec_argv({ "vm", "switch", "address", "public", vm_switch_addr })
	exec_argv({ "vm", "switch", "remove", "public", wired_if }); exec_argv({ "ifconfig", "vm-public", "deletem", wired_if })

	local pf_content = string.format(
		'wired_if   = "%s"\nwifi_if    = "%s"\nwifibox_if = "wifibox0"\nusb_if     = "ue0"\nvm_if      = "vm-public"\nvm_net     = "%s"\njail_net   = "%s"\n\n%s',
		wired_if, wifi_if, vm_net, jail_net, PF_BODY
	)
	local pf_cur = read_all("/etc/pf.conf")
	if pf_cur == nil or digest(pf_cur) ~= digest(pf_content) then
		local tmp_pf = "/tmp/bhyve-pf.conf." .. tostring(os.time())
		local f = io.open(tmp_pf, "wb")
		if not f then io.stderr:write("  ERRO Nao foi possivel criar staging de pf.conf.\n"); return 1 end
		f:write(pf_content); f:close()
		if os.execute("command -v pfctl >/dev/null 2>&1") and not os.execute(ELEVATE .. "pfctl -nf " .. q(tmp_pf)) then
			os.remove(tmp_pf); io.stderr:write("  ERRO pfctl -nf rejeitou regras; /etc/pf.conf preservado.\n"); return 1
		end
		exec_argv({ "install", "-m", "0644", tmp_pf, "/etc/pf.conf" }); os.remove(tmp_pf)
		if os.execute("command -v pfctl >/dev/null 2>&1") then
			if not exec_argv({ "service", "pflog", "status" }) then exec_argv({ "service", "pflog", "start" }) end
			exec_argv({ "service", "pf", "reload" })
		end
	end

	local host_user = os.getenv("HOST_USER") or os.getenv("SUDO_USER") or os.getenv("DOAS_USER") or os.getenv("USER") or capture("id -un")
	local host_home = os.getenv("HOST_HOME") or capture("awk -F: -v u=" .. q(host_user) .. " '$1 == u { print $6; exit }' /etc/passwd")
	if host_user ~= "root" and host_home ~= "" and exists(host_home) then
		local exp = string.format("%s -alldirs -mapall=%s -network %s -mask %s", host_home, host_user, net_addr or (base_ip .. ".0"), cidr_to_netmask(cidr))
		local lines, replaced = {}, false
		for ln in ((read_all("/etc/exports") or "") .. "\n"):gmatch("(.-)\n") do
			if ln:sub(1, #host_home) == host_home and ln:sub(#host_home + 1, #host_home + 1):match("%s") then
				if not replaced then lines[#lines + 1] = exp; replaced = true end
			elseif ln ~= "" or #lines > 0 then lines[#lines + 1] = ln end
		end
		while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
		if not replaced then lines[#lines + 1] = exp end
		if write_elev("/etc/exports", table.concat(lines, "\n") .. "\n", false) then exec_argv({ "service", "mountd", "reload" }) end
	end

	local raw = tonumber(capture("sysctl -n hw.realmem")) or tonumber(capture("sysctl -n hw.physmem")) or 0
	local vm_mem_gb = raw > 0 and math.max(1, math.min(4, math.floor(math.max(1, math.floor(raw / 1073741824 + 0.5)) * 2 / 16))) or 1
	local tpl_dir = "/" .. zfs_pool .. "/vm/.templates"
	exec_argv({ "mkdir", "-p", tpl_dir })
	local function make_tpl(cpus, extra)
		return string.format('loader="uefi"\ncpu=%d\nmemory=%dG\nnetwork0_type="virtio-net"\nnetwork0_switch="public"\ndisk0_type="virtio-blk"\ndisk0_name="disk0.img"\nutctime="yes"\n%s', cpus, vm_mem_gb, extra or "")
	end
	write_elev(tpl_dir .. "/debian.conf", make_tpl(4), false)
	for _, bt in ipairs({ "freebsd", "openbsd", "netbsd" }) do
		local extra = bt == "openbsd" and 'bhyve_options="-w"\ngraphics="yes"\ngraphics_listen="127.0.0.1"\ngraphics_res="1024x768"\ngraphics_wait="no"\nxhci_mouse="yes"\n' or ""
		write_elev(tpl_dir .. "/" .. bt .. ".conf", make_tpl(2, extra), false)
	end
	local deb_conf = "/" .. zfs_pool .. "/vm/debian/debian.conf"
	if exists(deb_conf) then
		os.execute(ELEVATE .. string.format("sed -i '' 's/^memory=.*/memory=%dG/' %s >/dev/null 2>&1", vm_mem_gb, q(deb_conf)))
		local dc = read_all(deb_conf) or ""
		if dc:find('graphics="yes"', 1, true) and not dc:find("graphics_listen=", 1, true) then
			write_elev(deb_conf, 'graphics_listen="127.0.0.1"\n', true)
		end
	end
	io.write("  OK Hipervisor e ambiente de virtualizacao configurados com sucesso!\n")
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
