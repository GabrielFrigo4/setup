#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Utility: FreeBSD Interface Isolation, Failover & Healing (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local stat_mod = req_opt("posix.sys.stat")
local unistd = req_opt("posix.unistd")
local PIN_FILE = "/var/run/net-switch.pin"
local WIRED_IF = os.getenv("NET_WIRED_IF") or "re0"
local USB_IF = os.getenv("NET_USB_IF") or "ue0"
local WIFIBOX_IPV6 = os.getenv("WIFIBOX_IPV6") == "1"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd) return os.execute(cmd .. " >/dev/null 2>&1") end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then return "" end
	local out = p:read("*a") or ""
	p:close()
	return out
end

local function sleep_s(sec)
	if unistd and type(unistd.sleep) == "function" then unistd.sleep(sec) else run("sleep " .. tostring(sec)) end
end

local function exists(path)
	if stat_mod and type(stat_mod.stat) == "function" then return stat_mod.stat(path) ~= nil end
	local f = io.open(path, "r")
	if f then f:close(); return true end
	return false
end

local function read_line1(path)
	local f = io.open(path, "r")
	if not f then return "" end
	local line = f:read("*l") or ""
	f:close()
	return line:match("^%s*(.-)%s*$") or ""
end

local function wired_up() return capture("ifconfig " .. q(WIRED_IF)):find("status: active", 1, true) ~= nil end
local function stop_rtsold() if not run("service rtsold onestop") then run("pkill -x rtsold") end end
local function flush_routes() run("route -4 delete default"); run("route -6 delete default") end
local function detect_wifi() return run("ifconfig wlan0") and "wlan0" or (run("ifconfig wifibox0") and "wifibox0" or nil) end

local function get_pinned()
	if not exists(PIN_FILE) then return nil end
	local pinned = read_line1(PIN_FILE)
	if pinned ~= "" and run("ifconfig " .. q(pinned)) then return pinned end
	os.remove(PIN_FILE)
	return nil
end

local function strip_iface(iface, keep_up)
	if not run("ifconfig " .. q(iface)) then return end
	run("service dhclient stop " .. q(iface))
	if iface:sub(1, 4) == "wlan" then run("service wpa_supplicant onestop " .. q(iface)) end
	run("resolvconf -f -d " .. q(iface))
	run("resolvconf -f -d " .. q(iface .. ":slaac"))
	for addr in capture("ifconfig " .. q(iface)):gmatch("%s+inet%s+(%d+%.%d+%.%d+%.%d+)") do
		run("ifconfig " .. q(iface) .. " inet " .. q(addr) .. " delete")
	end
	run("ifconfig " .. q(iface) .. " inet6 -accept_rtadv ifdisabled")
	run("ifconfig " .. q(iface) .. (keep_up and " up" or " down"))
end

local function wait_route(iface, max_sec)
	for _ = 1, (max_sec or 8) do
		if capture("ifconfig " .. q(iface)):find("inet ", 1, true)
			and capture("route -n get -inet default"):match("interface:%s+" .. iface .. "%f[%W]") then
			return true
		end
		sleep_s(1)
	end
	return false
end

local function activate_dhcp(iface, max_sec)
	run("resolvconf -f -d " .. q(iface))
	run("resolvconf -f -d " .. q(iface .. ":slaac"))
	local is_wb = iface:sub(1, 7) == "wifibox"
	local v6 = (is_wb and not WIFIBOX_IPV6) and "inet6 -accept_rtadv ifdisabled up" or "inet6 -ifdisabled accept_rtadv up"
	run("ifconfig " .. q(iface) .. " " .. v6)
	run("service dhclient forcerestart " .. q(iface))
	if not wait_route(iface, max_sec or 8) then return false end
	if not is_wb or WIFIBOX_IPV6 then run("/usr/sbin/rtsold -i -F -m -p /var/run/rtsold.pid " .. q(iface)) end
	return true
end

local switch_wifi

local function switch_wired()
	stop_rtsold()
	strip_iface("wifibox0", false); strip_iface("wlan0", false); strip_iface(USB_IF, true)
	flush_routes()
	if not activate_dhcp(WIRED_IF, 10) then
		run("logger -t net-auto-switch " .. q(WIRED_IF .. " sem DHCP/rota apos 10s; rollback para Wi-Fi."))
		switch_wifi()
	end
end

switch_wifi = function()
	local wi = detect_wifi()
	if not wi then return end
	stop_rtsold()
	strip_iface(WIRED_IF, true); strip_iface(USB_IF, true)
	strip_iface(wi == "wlan0" and "wifibox0" or "wlan0", false)
	flush_routes()
	if wi == "wlan0" then
		run("resolvconf -f -d wlan0"); run("resolvconf -f -d wlan0:slaac")
		run("ifconfig wlan0 inet6 -ifdisabled accept_rtadv up")
		if not run("pgrep -f 'wpa_supplicant.*wlan0'") then
			run("service wpa_supplicant onestart wlan0")
		elseif capture("wpa_cli -i wlan0 status"):find("wpa_state=INTERFACE_DISABLED", 1, true) then
			run("wpa_cli -i wlan0 reconnect")
		end
		for _ = 1, 8 do
			if capture("ifconfig wlan0"):find("status: associated", 1, true) then break end
			sleep_s(1)
		end
		if capture("ifconfig wlan0"):find("status: associated", 1, true) then
			run("service dhclient forcerestart wlan0"); wait_route("wlan0", 8)
		else
			run("service dhclient stop wlan0")
		end
		run("/usr/sbin/rtsold -i -F -m -p /var/run/rtsold.pid wlan0")
	else
		activate_dhcp(wi, 8)
	end
end

local function switch_usb()
	if not run("ifconfig " .. q(USB_IF)) then return end
	stop_rtsold()
	strip_iface(WIRED_IF, true); strip_iface("wifibox0", false); strip_iface("wlan0", false)
	flush_routes()
	activate_dhcp(USB_IF, 8)
end

local function auto_cascade()
	if wired_up() then switch_wired()
	elseif detect_wifi() then switch_wifi()
	elseif run("ifconfig " .. q(USB_IF)) then switch_usb()
	end
end

local function probe_ext() return run("ping -c 1 -t 2 1.1.1.1") or run("ping -c 1 -t 2 9.9.9.9") end

local function heal_net()
	if probe_ext() then return end
	local def_if = capture("route -n get -inet default"):match("interface:%s+(%S+)") or ""
	local pinned = get_pinned()
	if def_if == "" and pinned then def_if = pinned end
	run("logger -t net-auto-switch " .. q("Auto-cura acionada (iface=" .. (def_if ~= "" and def_if or "nenhuma") .. ")."))
	if def_if ~= "" and def_if:sub(1, 7) ~= "wifibox" and def_if:sub(1, 4) ~= "wlan" then return end
	if exists("/var/run/wpa_supplicant/wlan0") and run("command -v wpa_cli") then
		run("timeout 3 wpa_cli -i wlan0 reassociate"); sleep_s(2)
	end
	if def_if ~= "" then activate_dhcp(def_if, 6)
	elseif pinned then
		if pinned:sub(1, 7) == "wifibox" or pinned:sub(1, 4) == "wlan" then switch_wifi()
		elseif pinned == USB_IF then switch_usb()
		else switch_wired() end
	else auto_cascade() end
	sleep_s(2)
	if probe_ext() then return end
	if def_if == "wifibox0" or (def_if == "" and exists("/usr/local/etc/rc.d/wifibox")) then
		run("logger -t net-auto-switch 'Estagio 2: reiniciando servico wifibox...'")
		run("service wifibox restart")
		for _ = 1, 8 do
			if run("ifconfig wifibox0") then break end
			sleep_s(1)
		end
		if get_pinned() then switch_wifi() else auto_cascade() end
	end
end

local function main(argv)
	if not os.getenv("_NET_SWITCH_LOCKED") and run("command -v lockf") then
		local parts = { "env", "_NET_SWITCH_LOCKED=1", "lockf", "-s", "-t", "10", "/var/run/net-auto-switch.lock", q(argv[0]) }
		for i = 1, #argv do parts[#parts + 1] = q(argv[i]) end
		os.exit(os.execute(table.concat(parts, " ")) and 0 or 1)
	end
	local act = argv[1] or "auto"
	if act == "wired" then
		if not get_pinned() then sleep_s(2); if wired_up() then switch_wired() end end
	elseif act == "wifi" then
		if not get_pinned() then sleep_s(2); if not wired_up() then auto_cascade() end end
	elseif act == "usb" then
		switch_usb()
	elseif act == "usb-detach" then
		if exists(PIN_FILE) and read_line1(PIN_FILE):sub(1, 2) == "ue" then os.remove(PIN_FILE) end
		if not get_pinned() then auto_cascade() end
	elseif act == "heal" then
		heal_net()
	else
		os.remove(PIN_FILE); auto_cascade()
	end
	return 0
end

os.exit(main(arg))
