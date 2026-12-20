#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: Base System Terminals & /etc/ttys Canonical Aligner (flua)
-- ----------------------------------------------------------------

local function req_opt(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local fbsd = req_opt("fbsd")
local hash_mod = req_opt("hash")
local lfs = req_opt("lfs")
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

local function digest(data)
	if hash_mod and type(hash_mod.sha256) == "function" then
		local ok, h = pcall(hash_mod.sha256, data)
		if ok and h then return h end
	end
	return data
end

local function is_ly_getty(getty)
	local lower = (getty or ""):lower()
	if lower:match("/ly[%s\"']*$") or lower:find("/ly_wrapper", 1, true) then return true end
	if lower:match("%f[%a]ly%f[%A]") then return true end
	return false
end

local function parse_ttys_line(trimmed)
	local name, rest = trimmed:match("^(%S+)%s+(.*)$")
	if not name then return trimmed, "", "", "", "" end
	local getty, after
	if rest:sub(1, 1) == '"' then
		local close_idx = rest:find('"', 2, true)
		if close_idx then
			getty = rest:sub(1, close_idx)
			after = rest:sub(close_idx + 1)
		else
			getty, after = rest, ""
		end
	else
		getty, after = rest:match("^(%S+)%s*(.*)$")
		getty = getty or ""
		after = after or ""
	end
	local toks = {}
	for tok in after:gmatch("%S+") do toks[#toks + 1] = tok end
	local ttype = toks[1] or ""
	local status = toks[2] or ""
	local comments = #toks >= 3 and table.concat(toks, " ", 3) or ""
	return name, getty, ttype, status, comments
end

local function detect_ly_config(raw_ttys)
	local ly_enabled = capture("sysrc -n ly_enable") == "YES"
	local ly_tty = "ttyv1"
	for line in (raw_ttys .. "\n"):gmatch("(.-)\n") do
		local trimmed = line:match("^%s*(.-)%s*$") or ""
		if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
			local name, getty = parse_ttys_line(trimmed)
			if is_ly_getty(getty) then
				ly_enabled = true
				ly_tty = name
				break
			end
		end
	end
	for _, conf in ipairs({ "/usr/local/etc/ly/config.ini", "/etc/ly/config.ini" }) do
		local body = read_all(conf)
		if body then
			for ln in (body .. "\n"):gmatch("(.-)\n") do
				local val = ln:match("^%s*tty%s*=%s*(%S+)")
				if val then
					local num = tonumber(val)
					if num and num >= 1 then ly_tty = "ttyv" .. tostring(math.floor(num) - 1)
					elseif val:sub(1, 4) == "ttyv" then ly_tty = val end
					break
				end
			end
			break
		end
	end
	return ly_enabled, ly_tty
end

local function align_ttys(raw_ttys, ly_enabled, ly_tty)
	local out = {}
	for line in (raw_ttys .. "\n"):gmatch("(.-)\n") do
		local trimmed = line:match("^%s*(.-)%s*$") or ""
		if trimmed == "" then
			out[#out + 1] = ""
		elseif trimmed:sub(1, 1) == "#" then
			out[#out + 1] = line
		else
			local name, getty, ttype, status, comments = parse_ttys_line(trimmed)
			if ly_enabled and name == ly_tty then
				status = is_ly_getty(getty) and "on" or "off"
			end
			if comments ~= "" then
				out[#out + 1] = string.format("%-7s %-31s %-7s %-10s %s", name, getty, ttype, status, comments)
			else
				out[#out + 1] = string.format("%-7s %-31s %-7s %s", name, getty, ttype, status)
			end
		end
	end
	while #out > 0 and out[#out] == "" and raw_ttys:sub(-1) == "\n" do
		out[#out] = nil
		break
	end
	return table.concat(out, "\n") .. "\n"
end

local function main(argv)
	local target, dry_run = "/etc/ttys", false
	local i = 1
	while i <= #argv do
		local a = argv[i]
		if a == "--help" or a == "-h" then
			io.write("Uso: ttys.lua [--dry-run] [--file <caminho>]\nAlinha /etc/ttys em memoria com deteccao precisa de Ly e kbdcontrol.\n")
			return 0
		elseif a == "--dry-run" then dry_run = true
		elseif a == "--file" and argv[i + 1] then target = argv[i + 1]; i = i + 1 end
		i = i + 1
	end

	io.write("==> Alinhando e padronizando " .. target .. " (flua)...\n")
	if not exists(target) then
		io.write("  WARN Arquivo " .. target .. " nao encontrado.\n")
		return 0
	end

	local raw = read_all(target)
	if not raw then return 1 end
	local ly_enabled, ly_tty = detect_ly_config(raw)
	local aligned = align_ttys(raw, ly_enabled, ly_tty)

	if dry_run then
		io.write(string.format("  INFO dry-run: ly=%s tty=%s changed=%s\n", tostring(ly_enabled), ly_tty, tostring(digest(raw) ~= digest(aligned))))
		return 0
	end

	if digest(raw) ~= digest(aligned) then
		local tmp = "/tmp/ttys.aligned." .. tostring(os.time())
		local f = io.open(tmp, "wb")
		if not f then return 1 end
		f:write(aligned); f:close()
		exec_argv({ "install", "-m", "0644", tmp, target })
		os.remove(tmp)
	end

	if target == "/etc/ttys" and lfs and exists("/etc") then
		for entry in lfs.dir("/etc") do
			if entry == "ttys.bak" or entry:sub(1, 9) == "ttys.bak." then
				exec_argv({ "rm", "-f", "/etc/" .. entry })
			end
		end
	end

	if os.execute("command -v kbdcontrol >/dev/null 2>&1") then
		exec_argv({ "kbdcontrol", "-f", "65", "\x1b[1;5D" })
		exec_argv({ "kbdcontrol", "-f", "66", "\x1b[1;5C" })
	end

	io.write("  OK Configuracao do /etc/ttys alinhada com sucesso!\n")
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
