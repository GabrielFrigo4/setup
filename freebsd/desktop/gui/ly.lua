#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: Ly TUI Display Manager Configuration (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local fbsd = req_opt("fbsd")
local hash_mod = req_opt("hash")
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
	local tmp = "/tmp/ly-cfg." .. tostring(os.time())
	local f = io.open(tmp, "wb")
	if not f then return false end
	f:write(content); f:close()
	exec_argv({ "install", "-m", mode or "0644", tmp, path })
	os.remove(tmp)
	return true
end

local function update_gettytab(raw)
	local lines, skip = {}, false
	for ln in (raw .. "\n"):gmatch("(.-)\n") do
		if ln:sub(1, 3) == "Ly:" then
			skip = ln:sub(-1) == "\\"
		elseif skip then
			if ln:sub(-1) ~= "\\" then skip = false end
		else
			lines[#lines + 1] = ln
		end
	end
	while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Ly:\\"
	lines[#lines + 1] = "\t:lo=/usr/local/bin/ly_wrapper:\\"
	lines[#lines + 1] = "\t:al=root:"
	return table.concat(lines, "\n") .. "\n"
end

local function update_ttys(raw)
	local out, found = {}, false
	local target_ln = string.format("%-7s %-31s %-7s %-10s %s", "ttyv1", '"/usr/libexec/getty Ly"', "xterm", "on", "secure")
	for ln in (raw .. "\n"):gmatch("(.-)\n") do
		if ln:match("^%s*ttyv1%s+") then
			out[#out + 1] = target_ln
			found = true
		else
			out[#out + 1] = ln
		end
	end
	if #out > 0 and out[#out] == "" and raw:sub(-1) == "\n" then out[#out] = nil end
	if not found then out[#out + 1] = target_ln end
	return table.concat(out, "\n") .. "\n"
end

local INI_PAIRS = {
	{ "full_color", "false" },
	{ "bg", "0x00000000" },
	{ "fg", "0x00000008" },
	{ "border_fg", "0x00000007" },
	{ "error_bg", "0x00000000" },
	{ "error_fg", "0x01000002" },
	{ "start_cmd", "null" },
	{ "x_vt", "9" },
	{ "lang", "en" },
	{ "allow_empty_password", "false" },
	{ "clear_password", "true" },
	{ "hide_version_string", "true" },
	{ "clock", "%a %d/%m %H:%M" },
	{ "animation", "gameoflife" },
	{ "animation_frame_delay", "5" },
	{ "animation_timeout_sec", "0" },
	{ "gameoflife_fg", "0x00000005" },
	{ "gameoflife_frame_delay", "10" },
	{ "gameoflife_initial_density", "0.25" },
	{ "gameoflife_entropy_interval", "25" },
	{ "blank_box", "true" },
	{ "hide_borders", "false" },
	{ "numlock", "true" },
	{ "save", "true" },
}

local function update_ini(raw)
	local desired, seen, out = {}, {}, {}
	for _, pair in ipairs(INI_PAIRS) do desired[pair[1]] = pair[2] end
	for ln in (raw .. "\n"):gmatch("(.-)\n") do
		local key = ln:match("^%s*([%w_]+)%s*=")
		if key and desired[key] ~= nil then
			out[#out + 1] = key .. " = " .. desired[key]
			seen[key] = true
		else
			out[#out + 1] = ln
		end
	end
	if #out > 0 and out[#out] == "" and raw:sub(-1) == "\n" then out[#out] = nil end
	for _, pair in ipairs(INI_PAIRS) do
		if not seen[pair[1]] then out[#out + 1] = pair[1] .. " = " .. pair[2] end
	end
	return table.concat(out, "\n") .. "\n"
end

local function main(argv)
	if argv[1] == "--help" or argv[1] == "-h" then
		io.write("Uso: ly.lua [--help]\nConfigura Ly TUI Display Manager, gettytab, ttys, config.ini e newsyslog.\n")
		return 0
	end
	io.write("==> Configurando gerenciador de login Ly (flua)...\n")
	if not os.execute("pkg info -e ly >/dev/null 2>&1") then
		if not exec_argv({ "pkg", "install", "--yes", "x11/ly" }) then
			io.stderr:write("  ERRO Falha ao instalar x11/ly.\n")
			return 1
		end
	end
	if capture("sysrc -n sddm_enable") ~= "NO" then exec_argv({ "sysrc", 'sddm_enable="NO"' }) end
	if exists("/usr/local/bin/ly-wrapper") then exec_argv({ "rm", "-f", "/usr/local/bin/ly-wrapper" }) end
	if exists("/usr/local/bin/ly_wrapper") then exec_argv({ "chmod", "0755", "/usr/local/bin/ly_wrapper" }) end

	local gt = read_all("/etc/gettytab")
	if gt then write_if_changed("/etc/gettytab", update_gettytab(gt), "0644") end
	local tt = read_all("/etc/ttys")
	if tt then write_if_changed("/etc/ttys", update_ttys(tt), "0644") end

	local ly_dir = "/usr/local/etc/ly"
	if not exists(ly_dir .. "/setup.sh") and exists(ly_dir .. "/setup.sh.sample") then
		exec_argv({ "cp", ly_dir .. "/setup.sh.sample", ly_dir .. "/setup.sh" })
	end
	if exists(ly_dir .. "/setup.sh") then exec_argv({ "chmod", "0755", ly_dir .. "/setup.sh" }) end
	if not exists(ly_dir .. "/config.ini") and exists(ly_dir .. "/config.ini.sample") then
		exec_argv({ "cp", ly_dir .. "/config.ini.sample", ly_dir .. "/config.ini" })
	end
	local ini = read_all(ly_dir .. "/config.ini")
	if ini then write_if_changed(ly_dir .. "/config.ini", update_ini(ini), "0644") end

	exec_argv({ "mkdir", "-p", "/usr/local/etc/newsyslog.conf.d" })
	write_if_changed("/usr/local/etc/newsyslog.conf.d/ly.conf", "/var/log/ly.log                         644  5     512  *     JNC\n", "0644")
	io.write("  OK Gerenciador de login Ly configurado com sucesso!\n")
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
