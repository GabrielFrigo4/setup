#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: FreeBSD Native Jails Subsystem & Inventory (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local fbsd = req_opt("fbsd")
local jail_mod = req_opt("jail")
local lfs = req_opt("lfs")
local stat_mod = req_opt("posix.sys.stat")
local ucl = req_opt("ucl")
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
	if lfs and type(lfs.attributes) == "function" then return lfs.attributes(path) ~= nil end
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

local function list_conf_d()
	local files = {}
	if not exists("/etc/jail.conf.d") then return files end
	if lfs and type(lfs.dir) == "function" then
		for entry in lfs.dir("/etc/jail.conf.d") do
			if entry:sub(-5) == ".conf" then files[#files + 1] = entry end
		end
	else
		for line in capture("find /etc/jail.conf.d -mindepth 1 -maxdepth 1 -name '*.conf'"):gmatch("[^\n]+") do
			files[#files + 1] = line:match("([^/]+)$") or line
		end
	end
	table.sort(files)
	return files
end

local function list_running_jails()
	local items = {}
	if not jail_mod or type(jail_mod.list) ~= "function" then return items end
	local params = { "jid", "name", "path", "host.hostname", "ip4.addr" }
	if type(jail_mod.allparams) == "function" then
		local ok_all, allp = pcall(jail_mod.allparams)
		if ok_all and type(allp) == "table" then
			local avail = {}
			for _, p in ipairs(allp) do avail[p] = true end
			if avail["meta"] then params[#params + 1] = "meta" end
			if avail["env"] then params[#params + 1] = "env" end
		end
	end
	local ok, iter, state, init = pcall(jail_mod.list, params)
	if not ok or type(iter) ~= "function" then return items end
	for j in iter, state, init do
		items[#items + 1] = {
			jid = j.jid,
			name = j.name or "",
			path = j.path or "",
			hostname = j["host.hostname"] or "",
			ip4 = j["ip4.addr"] or "",
			meta = j.meta or "",
			env = j.env or "",
		}
	end
	return items
end

local function json_escape(s)
	return tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
end

local function to_json(val)
	if ucl and type(ucl.to_json) == "function" then
		local ok, res = pcall(ucl.to_json, val)
		if ok and type(res) == "string" then return res end
	end
	local t = type(val)
	if t == "nil" then return "null"
	elseif t == "boolean" or t == "number" then return tostring(val)
	elseif t == "string" then return '"' .. json_escape(val) .. '"'
	elseif t == "table" then
		local is_arr = (#val > 0)
		local parts = {}
		if is_arr then
			for i = 1, #val do parts[i] = to_json(val[i]) end
			return "[" .. table.concat(parts, ",") .. "]"
		else
			local keys = {}
			for k in pairs(val) do keys[#keys + 1] = k end
			table.sort(keys)
			for _, k in ipairs(keys) do
				parts[#parts + 1] = '"' .. json_escape(k) .. '":' .. to_json(val[k])
			end
			return "{" .. table.concat(parts, ",") .. "}"
		end
	end
	return "null"
end

local function cmd_status(as_json)
	local conf_body = read_all("/etc/jail.conf") or ""
	local conf_d = list_conf_d()
	local running = list_running_jails()
	local data = {
		jail_enable = capture("sysrc -n jail_enable"),
		has_jail_conf = exists("/etc/jail.conf"),
		has_inline_jails = conf_body:find("{", 1, true) ~= nil,
		conf_d_files = conf_d,
		running_count = #running,
		running = running,
	}
	if as_json then
		io.write(to_json(data) .. "\n")
	else
		io.write(string.format("jail_enable=%s | conf.d=%d | running=%d\n", data.jail_enable ~= "" and data.jail_enable or "NO", #conf_d, #running))
		for _, j in ipairs(running) do
			io.write(string.format("  - [%s] %s (%s) path=%s\n", tostring(j.jid or "?"), j.name, j.ip4 ~= "" and j.ip4 or "no-ip4", j.path))
		end
	end
	return 0
end

local function cmd_setup()
	io.write("==> Configurando subsistema nativo de Jails (flua)...\n")
	exec_argv({ "mkdir", "-p", "/usr/jails" })
	if not exists("/etc/jail.conf") then
		exec_argv({ "touch", "/etc/jail.conf" })
		exec_argv({ "chmod", "0644", "/etc/jail.conf" })
	end
	local conf_body = read_all("/etc/jail.conf") or ""
	local has_configured = conf_body:find("{", 1, true) ~= nil or #list_conf_d() > 0
	if has_configured then
		exec_argv({ "sysrc", 'jail_enable="YES"' })
		io.write("  OK Subsistema de Jails ativo com jails configuradas!\n")
	else
		if capture("sysrc -n jail_enable") == "YES" then exec_argv({ "sysrc", 'jail_enable="NO"' }) end
		io.write("  OK Estrutura base de Jails provisionada com seguranca!\n")
	end
	return 0
end

local function main(argv)
	local act = argv[1] or "setup"
	if act == "--help" or act == "-h" then
		io.write("Uso: jails.lua [setup|status [--json]|--json]\nProvisiona /usr/jails e fornece inventario nativo via jail(3lua) + ucl.\n")
		return 0
	elseif act == "--json" then
		return cmd_status(true)
	elseif act == "status" then
		return cmd_status(argv[2] == "--json")
	end
	return cmd_setup()
end

os.exit(main(rawget(_G, "arg") or {}))
