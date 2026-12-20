#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Utility: FreeBSD VT Dynamic Console Font Scaler (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local fbsd = req_opt("fbsd")
local kenv_mod = req_opt("freebsd.kenv")
local lfs = req_opt("lfs")
local stat_mod = req_opt("posix.sys.stat")

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then return "" end
	local out = p:read("*a") or ""
	p:close()
	return out:match("^%s*(.-)%s*$") or ""
end

local function exec_argv(argv)
	if fbsd and type(fbsd.exec) == "function" then
		local ok, rc = pcall(fbsd.exec, argv)
		if ok then return rc == 0 or rc == true end
	end
	local parts = {}
	for i = 1, #argv do parts[i] = q(argv[i]) end
	return os.execute(table.concat(parts, " ") .. " >/dev/null 2>&1") and true or false
end

local function exists(path)
	if stat_mod and type(stat_mod.stat) == "function" then return stat_mod.stat(path) ~= nil end
	if lfs and type(lfs.attributes) == "function" then return lfs.attributes(path) ~= nil end
	local f = io.open(path, "r")
	if f then f:close(); return true end
	return false
end

local function get_kenv(key)
	if kenv_mod and type(kenv_mod.get) == "function" then
		local ok, val = pcall(kenv_mod.get, key)
		if ok and type(val) == "string" and val ~= "" then return val end
	end
	return capture("kenv -q " .. q(key))
end

local function detect_height()
	local mode = capture("sysctl -n kern.vt.fb.default_mode")
	if mode == "" then mode = get_kenv("kern.vt.fb.default_mode") end
	local h = tonumber(mode:match("x(%d+)"))
	if h and h > 0 then return h end

	local dmesg = capture("dmesg")
	if dmesg == "" then
		local f = io.open("/var/run/dmesg.boot", "r")
		if f then dmesg = f:read("*a") or ""; f:close() end
	end
	local last_h = 0
	for ln in (dmesg .. "\n"):gmatch("(.-)\n") do
		if ln:find("VT(", 1, true) or ln:find("drm", 1, true) or ln:find("fb", 1, true) or ln:find("mode", 1, true) or ln:find("resolution", 1, true) then
			for _, hh in ln:gmatch("(%d%d%d%d?)x(%d%d%d%d?)") do
				last_h = tonumber(hh) or last_h
			end
		end
	end
	return last_h
end

local function select_font(height)
	if height >= 2160 then
		return os.getenv("SPLEEN_DENSE") == "1" and "spleen-16x32" or "spleen-32x64"
	elseif height >= 1440 then
		return "spleen-16x32"
	elseif height >= 1080 then
		return "spleen-12x24"
	end
	return "spleen-8x16"
end

local function main(argv)
	local mode = argv[1] or "apply"
	if mode == "--help" or mode == "-h" then
		io.write("Uso: vt-autofont.lua [apply|--detect|--dry-run]\nDetecta resolucao VT via freebsd.kenv/sysctl/dmesg e aplica fonte Spleen.\n")
		return 0
	end
	local height = detect_height()
	local font = select_font(height)
	if mode == "--detect" or mode == "--dry-run" then
		io.write(string.format("height=%d font=%s\n", height, font))
		return 0
	end

	local cur_flags = capture("sysrc -n allscreens_flags")
	if not cur_flags:find("-f " .. font, 1, true) then
		exec_argv({ "sysrc", 'allscreens_flags="-f ' .. font .. '"' })
	end

	local fnt_path = "/usr/share/vt/fonts/" .. font .. ".fnt"
	if exists(fnt_path) and lfs and exists("/dev") then
		for entry in lfs.dir("/dev") do
			if entry:sub(1, 4) == "ttyv" then
				os.execute("vidcontrol -f " .. q(fnt_path) .. " < " .. q("/dev/" .. entry) .. " >/dev/null 2>&1")
			end
		end
	end
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
