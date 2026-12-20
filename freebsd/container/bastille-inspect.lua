#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Utility: BastilleBSD Native Inspection & Drift Layer (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local jail_mod = req_opt("jail")
local lfs = req_opt("lfs")
local stat_mod = req_opt("posix.sys.stat")
local ucl = req_opt("ucl")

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

local function list_subdirs(dir)
	local items = {}
	if not exists(dir) or not lfs or type(lfs.dir) ~= "function" then return items end
	for entry in lfs.dir(dir) do
		if entry ~= "." and entry ~= ".." then
			local attr = lfs.attributes(dir .. "/" .. entry)
			if attr and attr.mode == "directory" then items[#items + 1] = entry end
		end
	end
	table.sort(items)
	return items
end

local function list_running_bastille()
	local items = {}
	if not jail_mod or type(jail_mod.list) ~= "function" then return items end
	local params = { "jid", "name", "path", "ip4.addr" }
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
		local path = j.path or ""
		if path:find("/bastille/", 1, true) then
			items[#items + 1] = {
				jid = j.jid,
				name = j.name or "",
				path = path,
				ip4 = j["ip4.addr"] or "",
				meta = j.meta or "",
				env = j.env or "",
			}
		end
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
		local parts = {}
		if #val > 0 then
			for i = 1, #val do parts[i] = to_json(val[i]) end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for k in pairs(val) do keys[#keys + 1] = k end
		table.sort(keys)
		for _, k in ipairs(keys) do parts[#parts + 1] = '"' .. json_escape(k) .. '":' .. to_json(val[k]) end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end

local function main(argv)
	local a1 = argv[1] or "status"
	if a1 == "--help" or a1 == "-h" then
		io.write("Uso: bastille-inspect.lua [status|--json]\nInspeciona jails BastilleBSD via jail(3lua), lfs e verifica drift no rc.d.\n")
		return 0
	end
	local base = os.getenv("BASTILLE_PREFIX") or "/usr/local/bastille"
	local rc_body = read_all("/usr/local/etc/rc.d/bastille") or ""
	local rc_drift = rc_body:match("jailsdir%}[/\"]*%*") ~= nil
	local data = {
		prefix = base,
		installed = exists("/usr/local/bin/bastille"),
		rc_drift = rc_drift,
		jails = list_subdirs(base .. "/jails"),
		releases = list_subdirs(base .. "/releases"),
		templates = list_subdirs(base .. "/templates"),
		running = list_running_bastille(),
	}
	if a1 == "--json" or argv[2] == "--json" then
		io.write(to_json(data) .. "\n")
	else
		io.write(string.format("Bastille: installed=%s | jails=%d | running=%d | releases=%d | rc_drift=%s\n",
			tostring(data.installed), #data.jails, #data.running, #data.releases, tostring(data.rc_drift)))
	end
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
