#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Utility: FreeBSD Interface Isolation, Failover & Watchdog (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local fbsd = req_opt("fbsd")
local stat_mod = req_opt("posix.sys.stat")
local unistd = req_opt("posix.unistd")
local PIN_FILE = "/var/run/net-switch.pin"
local WIRED_IF = os.getenv("NET_WIRED_IF") or "re0"
local USB_IF = os.getenv("NET_USB_IF") or "ue0"
local WIFIBOX_IPV6 = os.getenv("WIFIBOX_IPV6") == "1"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd) return os.execute(cmd .. " >/dev/null 2>&1") and true or false end

local function exec_argv(argv)
	if fbsd and type(fbsd.exec) == "function" then
		local ok, rc = pcall(fbsd.exec, argv)
		if ok then return rc == 0 or rc == true end
	end
	local parts = {}
	for i = 1, #argv do parts[i] = q(argv[i]) end
	return run(table.concat(parts, " "))
end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then return "" end
	local out = p:read("*a") or ""
	p:close()
	return out
end

local function sleep_s(sec)
	if unistd and type(unistd.sleep) == "function" then unistd.sleep(sec) else exec_argv({ "sleep", tostring(sec) }) end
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
local function stop_rtsold() if not exec_argv({ "service", "rtsold", "onestop" }) then exec_argv({ "pkill", "-x", "rtsold" }) end end
local function flush_routes() exec_argv({ "route", "-4", "delete", "default" }); exec_argv({ "route", "-6", "delete", "default" }) end
local function detect_wifi() return exec_argv({ "ifconfig", "wlan0" }) and "wlan0" or (exec_argv({ "ifconfig", "wifibox0" }) and "wifibox0" or nil) end

local function get_pinned()
	if not exists(PIN_FILE) then return nil end
	local pinned = read_line1(PIN_FILE)
	if pinned ~= "" and exec_argv({ "ifconfig", pinned }) then return pinned end
	os.remove(PIN_FILE)
	return nil
end

local function strip_iface(iface, keep_up)
	if not exec_argv({ "ifconfig", iface }) then return end
	exec_argv({ "service", "dhclient", "stop", iface })
	if iface:sub(1, 4) == "wlan" then exec_argv({ "service", "wpa_supplicant", "onestop", iface }) end
	exec_argv({ "resolvconf", "-f", "-d", iface })
	exec_argv({ "resolvconf", "-f", "-d", iface .. ":slaac" })
	for addr in capture("ifconfig " .. q(iface)):gmatch("%s+inet%s+(%d+%.%d+%.%d+%.%d+)") do
		exec_argv({ "ifconfig", iface, "inet", addr, "delete" })
	end
	exec_argv({ "ifconfig", iface, "inet6", "-accept_rtadv", "ifdisabled" })
	exec_argv({ "ifconfig", iface, keep_up and "up" or "down" })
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
	exec_argv({ "resolvconf", "-f", "-d", iface })
	exec_argv({ "resolvconf", "-f", "-d", iface .. ":slaac" })
	local is_wb = iface:sub(1, 7) == "wifibox"
	if is_wb and not WIFIBOX_IPV6 then
		exec_argv({ "ifconfig", iface, "inet6", "-accept_rtadv", "ifdisabled", "up" })
	else
		exec_argv({ "ifconfig", iface, "inet6", "-ifdisabled", "accept_rtadv", "up" })
	end
	exec_argv({ "service", "dhclient", "forcerestart", iface })
	if not wait_route(iface, max_sec or 8) then return false end
	if not is_wb or WIFIBOX_IPV6 then exec_argv({ "/usr/sbin/rtsold", "-i", "-F", "-m", "-p", "/var/run/rtsold.pid", iface }) end
	return true
end

local switch_wifi

local function switch_wired()
	stop_rtsold()
	strip_iface("wifibox0", false); strip_iface("wlan0", false); strip_iface(USB_IF, true)
	flush_routes()
	if not activate_dhcp(WIRED_IF, 10) then
		exec_argv({ "logger", "-t", "net-auto-switch", WIRED_IF .. " sem DHCP/rota apos 10s; rollback para Wi-Fi." })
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
		exec_argv({ "resolvconf", "-f", "-d", "wlan0" }); exec_argv({ "resolvconf", "-f", "-d", "wlan0:slaac" })
		exec_argv({ "ifconfig", "wlan0", "inet6", "-ifdisabled", "accept_rtadv", "up" })
		if not run("pgrep -f 'wpa_supplicant.*wlan0'") then
			exec_argv({ "service", "wpa_supplicant", "onestart", "wlan0" })
		elseif capture("wpa_cli -i wlan0 status"):find("wpa_state=INTERFACE_DISABLED", 1, true) then
			exec_argv({ "wpa_cli", "-i", "wlan0", "reconnect" })
		end
		for _ = 1, 8 do
			if capture("ifconfig wlan0"):find("status: associated", 1, true) then break end
			sleep_s(1)
		end
		if capture("ifconfig wlan0"):find("status: associated", 1, true) then
			exec_argv({ "service", "dhclient", "forcerestart", "wlan0" }); wait_route("wlan0", 8)
		else
			exec_argv({ "service", "dhclient", "stop", "wlan0" })
		end
		exec_argv({ "/usr/sbin/rtsold", "-i", "-F", "-m", "-p", "/var/run/rtsold.pid", "wlan0" })
	else
		activate_dhcp(wi, 8)
	end
end

local function switch_usb()
	if not exec_argv({ "ifconfig", USB_IF }) then return end
	stop_rtsold()
	strip_iface(WIRED_IF, true); strip_iface("wifibox0", false); strip_iface("wlan0", false)
	flush_routes()
	activate_dhcp(USB_IF, 8)
end

local function auto_cascade()
	if wired_up() then switch_wired()
	elseif detect_wifi() then switch_wifi()
	elseif exec_argv({ "ifconfig", USB_IF }) then switch_usb()
	end
end

local function probe_ext() return exec_argv({ "ping", "-c", "1", "-t", "2", "1.1.1.1" }) or exec_argv({ "ping", "-c", "1", "-t", "2", "9.9.9.9" }) end

local function heal_net()
	if probe_ext() then return end
	local def_if = capture("route -n get -inet default"):match("interface:%s+(%S+)") or ""
	local pinned = get_pinned()
	if def_if == "" and pinned then def_if = pinned end
	exec_argv({ "logger", "-t", "net-auto-switch", "Auto-cura acionada (iface=" .. (def_if ~= "" and def_if or "nenhuma") .. ")." })
	if def_if ~= "" and def_if:sub(1, 7) ~= "wifibox" and def_if:sub(1, 4) ~= "wlan" then return end
	if exists("/var/run/wpa_supplicant/wlan0") and run("command -v wpa_cli") then
		exec_argv({ "timeout", "3", "wpa_cli", "-i", "wlan0", "reassociate" }); sleep_s(2)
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
		exec_argv({ "logger", "-t", "net-auto-switch", "Estagio 2: reiniciando servico wifibox..." })
		exec_argv({ "service", "wifibox", "restart" })
		for _ = 1, 8 do
			if exec_argv({ "ifconfig", "wifibox0" }) then break end
			sleep_s(1)
		end
		if get_pinned() then switch_wifi() else auto_cascade() end
	end
end

local function watch_loop(argv)
	local interval, max_fails, cooldown, once = 20, 3, 60, false
	for i = 2, #argv do
		if argv[i] == "--once" then once = true
		elseif argv[i] == "--interval" and argv[i + 1] then interval = tonumber(argv[i + 1]) or 20 end
	end
	local fails, last_heal = 0, 0
	while true do
		if not once then sleep_s(interval) end
		local def_if = capture("route -n get -inet default"):match("interface:%s+(%S+)") or ""
		if def_if == "" or def_if:sub(1, 7) == "wifibox" or def_if:sub(1, 4) == "wlan" then
			if probe_ext() then
				fails = 0
			else
				fails = fails + 1
				local now = os.time()
				if fails >= max_fails and (now - last_heal) >= cooldown then
					last_heal = now; fails = 0
					heal_net()
				end
			end
		else
			fails = 0
		end
		if once then break end
	end
end

local function main(argv)
	local act = argv[1] or "auto"
	if act == "--help" or act == "-h" then
		io.write("Uso: net-auto-switch.lua [auto|wired|wifi|usb|usb-detach|heal|watch [--once]]\n")
		return 0
	end
	if act == "watch" then watch_loop(argv); return 0 end
	if not os.getenv("_NET_SWITCH_LOCKED") and run("command -v lockf") then
		local parts = { "env", "_NET_SWITCH_LOCKED=1", "lockf", "-s", "-t", "10", "/var/run/net-auto-switch.lock", q(argv[0]) }
		for i = 1, #argv do parts[#parts + 1] = q(argv[i]) end
		os.exit(os.execute(table.concat(parts, " ")) and 0 or 1)
	end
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

os.exit(main(rawget(_G, "arg") or {}))
