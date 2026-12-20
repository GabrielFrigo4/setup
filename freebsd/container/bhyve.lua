#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: FreeBSD Bhyve Virtualization & PF Hardening (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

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

local function detect_elevate()
	if unistd and type(unistd.geteuid) == "function" and unistd.geteuid() == 0 then return "" end
	if capture("id -u"):match("%d+") == "0" then return "" end
	local e = os.getenv("ELEVATE")
	if e and e ~= "" then return e .. " " end
	if os.execute("command -v doas >/dev/null 2>&1") then return "doas " end
	if os.execute("command -v sudo >/dev/null 2>&1") then return "sudo " end
	return ""
end

local ELEVATE = detect_elevate()
local function run_elev(cmd) return os.execute(ELEVATE .. cmd .. " >/dev/null 2>&1") end
local function write_elev(path, content, append)
	os.execute(string.format("printf %%s %s | %stee %s%s >/dev/null", q(content), ELEVATE, append and "-a " or "", q(path)))
end

local function exists(path)
	if stat_mod and type(stat_mod.stat) == "function" then return stat_mod.stat(path) ~= nil end
	local f = io.open(path, "r")
	if f then f:close(); return true end
	return false
end

local function is_ignored_if(name)
	for _, pfx in ipairs({ "lo", "wlan", "vm-", "bastille", "pflog", "enc", "tap", "tun", "bridge", "epair", "cni-" }) do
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

local function main()
	io.write("==> Configurando hipervisor Bhyve e rede virtual (flua)...\n")
	local zfs_pool = os.getenv("ZFS_POOL")
	if not zfs_pool or zfs_pool == "" then zfs_pool = capture("zpool list -H -o name"):match("([^\n]+)") or "zroot" end
	local wired_if = os.getenv("WIRED_IF") or detect_wired_if()
	local wifi_if = os.getenv("WIFI_IF") or detect_wifi_if()
	local vm_net = os.getenv("VM_NET") or "192.168.8.0/24"
	local jail_net = os.getenv("JAIL_NET") or "192.168.10.0/24"
	local base_ip, cidr = vm_net:match("^(%d+%.%d+%.%d+)%.%d+/(%d+)$")
	local vm_switch_addr = os.getenv("VM_SWITCH_ADDR") or ((base_ip or "192.168.8") .. ".1/" .. (cidr or "24"))

	os.execute(ELEVATE .. "pkg install --yes sysutils/vm-bhyve sysutils/bhyve-firmware net/tigervnc-viewer")
	for _, kv in ipairs({
		'vm_enable="YES"', 'vm_dir="zfs:' .. zfs_pool .. '/vm"', 'vm_list=""',
		'gateway_enable="YES"', 'pf_enable="YES"', 'pflog_enable="YES"', 'pf_rules="/etc/pf.conf"',
		'rpcbind_enable="YES"', 'nfs_server_enable="YES"', 'mountd_enable="YES"',
	}) do run_elev("sysrc " .. q(kv)) end

	if not os.execute("grep -q 'net.link.bridge.pfil_member=0' /etc/sysctl.conf 2>/dev/null") then
		write_elev("/etc/sysctl.conf", "net.link.bridge.pfil_member=0\nnet.link.bridge.pfil_bridge=0\n", true)
	end
	run_elev("sysctl net.link.bridge.pfil_member=0"); run_elev("sysctl net.link.bridge.pfil_bridge=0")
	run_elev("zfs create -o mountpoint=" .. q("/" .. zfs_pool .. "/vm") .. " " .. q(zfs_pool .. "/vm"))
	run_elev("vm init"); run_elev("vm switch create public")
	run_elev("vm switch address public " .. q(vm_switch_addr))
	run_elev("vm switch remove public " .. q(wired_if))
	run_elev("ifconfig vm-public deletem " .. q(wired_if))

	local pf_head = string.format(
		'wired_if   = "%s"\nwifi_if    = "%s"\nwifibox_if = "wifibox0"\nusb_if     = "ue0"\nvm_if      = "vm-public"\nvm_net     = "%s"\njail_net   = "%s"\n\n',
		wired_if, wifi_if, vm_net, jail_net
	)
	write_elev("/etc/pf.conf", pf_head .. PF_BODY, false)
	if os.execute("command -v pfctl >/dev/null 2>&1") then
		if not os.execute(ELEVATE .. "pfctl -nf /etc/pf.conf") then return 1 end
		if not run_elev("service pflog status") then run_elev("service pflog start") end
		run_elev("service pf reload")
	end

	local host_user = os.getenv("HOST_USER") or os.getenv("SUDO_USER") or os.getenv("DOAS_USER") or os.getenv("USER") or capture("id -un")
	local host_home = os.getenv("HOST_HOME") or capture("awk -F: -v u=" .. q(host_user) .. " '$1 == u { print $6; exit }' /etc/passwd")
	if host_user ~= "root" and host_home ~= "" and exists(host_home) then
		local exp = string.format("%s -alldirs -mapall=%s -network 192.168.8.0 -mask 255.255.255.0\n", host_home, host_user)
		if not os.execute("grep -q " .. q("^" .. host_home .. "[[:space:]].*-network 192\\.168\\.8\\.0") .. " /etc/exports 2>/dev/null") then
			if os.execute("grep -q " .. q("^" .. host_home .. "[[:space:]]") .. " /etc/exports 2>/dev/null") then
				run_elev("sed -i '' " .. q("\\|^" .. host_home .. "[[:space:]]|d") .. " /etc/exports")
			end
			write_elev("/etc/exports", exp, true); run_elev("service mountd reload")
		end
	end

	local raw = tonumber(capture("sysctl -n hw.realmem")) or tonumber(capture("sysctl -n hw.physmem")) or 0
	local vm_mem_gb = raw > 0 and math.max(1, math.min(4, math.floor(math.max(1, math.floor(raw / 1073741824 + 0.5)) * 2 / 16))) or 1
	local tpl_dir = "/" .. zfs_pool .. "/vm/.templates"
	run_elev("mkdir -p " .. q(tpl_dir))
	local function make_tpl(cpus, extra)
		return string.format('loader="uefi"\ncpu=%d\nmemory=%dG\nnetwork0_type="virtio-net"\nnetwork0_switch="public"\ndisk0_type="virtio-blk"\ndisk0_name="disk0.img"\nutctime="yes"\n%s', cpus, vm_mem_gb, extra or "")
	end
	write_elev(tpl_dir .. "/debian.conf", make_tpl(4), false)
	for _, bt in ipairs({ "freebsd", "openbsd", "netbsd" }) do
		local extra = bt == "openbsd" and 'bhyve_options="-w"\ngraphics="yes"\ngraphics_res="1024x768"\ngraphics_wait="no"\nxhci_mouse="yes"\n' or ""
		write_elev(tpl_dir .. "/" .. bt .. ".conf", make_tpl(2, extra), false)
	end

	local deb_conf = "/" .. zfs_pool .. "/vm/debian/debian.conf"
	if exists(deb_conf) then
		run_elev(string.format("sed -i '' 's/^memory=.*/memory=%dG/' %s", vm_mem_gb, q(deb_conf)))
		if os.execute("grep -q '^graphics=\"yes\"' " .. q(deb_conf) .. " 2>/dev/null")
			and not os.execute("grep -q '^graphics_listen=' " .. q(deb_conf) .. " 2>/dev/null") then
			write_elev(deb_conf, 'graphics_listen="127.0.0.1"\n', true)
		end
	end
	io.write("  OK Hipervisor e ambiente de virtualizacao configurados com sucesso!\n")
	return 0
end

os.exit(main())
