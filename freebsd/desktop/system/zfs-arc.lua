#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: ZFS ARC Dynamic Memory Limiter & Host/VM Tuning (flua)
-- ----------------------------------------------------------------

local function require_optional(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local hash_mod = require_optional("hash")
local lfs = require_optional("lfs")
local stat_mod = require_optional("posix.sys.stat")
local unistd = require_optional("posix.unistd")

local function is_root()
	if unistd and type(unistd.geteuid) == "function" then return unistd.geteuid() == 0 end
	local p = io.popen("id -u 2>/dev/null")
	if not p then return false end
	local out = (p:read("*a") or ""):match("%d+")
	p:close()
	return out == "0"
end

local function detect_elevate_cmd()
	if is_root() then return nil end
	local env_el = os.getenv("ELEVATE")
	if env_el and env_el ~= "" then return env_el end
	if os.execute("command -v doas >/dev/null 2>&1") then return "doas" end
	if os.execute("command -v sudo >/dev/null 2>&1") then return "sudo" end
	return nil
end

local ELEV_BIN = detect_elevate_cmd()
local ELEVATE = ELEV_BIN and (ELEV_BIN .. " ") or ""

local function sh_quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function exec_argv(argv)
	local full = {}
	if ELEV_BIN then full[1] = ELEV_BIN end
	for i = 1, #argv do full[#full + 1] = argv[i] end
	local parts = {}
	for i = 1, #full do parts[i] = sh_quote(full[i]) end
	return os.execute(table.concat(parts, " ") .. " >/dev/null 2>&1") and true or false
end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then return "" end
	local out = p:read("*a") or ""
	p:close()
	return out:match("^%s*(.-)%s*$") or ""
end

local function run_elev(cmd) return os.execute(ELEVATE .. cmd .. " >/dev/null 2>&1") and true or false end

local function path_exists(path)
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

local function detect_zfs_pool()
	local env_pool = os.getenv("ZFS_POOL")
	if env_pool and env_pool ~= "" then return env_pool end
	return capture("zpool list -H -o name"):match("([^\n]+)") or ""
end

local function scrub_file(path)
	if path_exists(path) then
		run_elev("sed -i '' -e '/#.*ZFS ARC/d' -e '/vfs\\.zfs\\.arc/d' -e '/vfs\\.zfs\\.txg/d' " .. sh_quote(path))
	end
end

local function install_arcstat()
	if path_exists("/usr/local/bin/arcstat") or not os.execute("command -v fetch >/dev/null 2>&1") then return end
	io.write("  -> Instalando arcstat OpenZFS...\n")
	local tmp_raw = "/tmp/arcstat.in." .. tostring(os.time())
	local tmp_out = "/tmp/arcstat.out." .. tostring(os.time())
	local url = "https://raw.githubusercontent.com/openzfs/zfs/master/cmd/arcstat/arcstat.in"
	if not os.execute("fetch -qo " .. sh_quote(tmp_raw) .. " " .. sh_quote(url) .. " >/dev/null 2>&1") then
		os.remove(tmp_raw)
		io.write("  WARN Falha ao baixar arcstat.in; mantendo sistema sem sobrescrever.\n")
		return
	end
	local raw = read_all(tmp_raw) or ""
	os.remove(tmp_raw)
	if #raw < 200 or not raw:find("arcstat", 1, true) then
		io.write("  WARN Conteudo de arcstat.in invalido ou vazio; instalacao abortada.\n")
		return
	end
	local rendered = raw:gsub("@PYTHON_SHEBANG@", "#!/usr/bin/env python3")
	local f = io.open(tmp_out, "wb")
	if not f then return end
	f:write(rendered); f:close()
	local _ = digest(rendered)
	exec_argv({ "install", "-m", "0755", tmp_out, "/usr/local/bin/arcstat" })
	os.remove(tmp_out)
end

local function main(argv)
	if argv[1] == "--help" or argv[1] == "-h" then
		io.write("Uso: zfs-arc.lua [--help]\nCalcula e aplica limites dinamicos de memoria ZFS ARC e zvol swap.\n")
		return 0
	end
	io.write("==> Calculando limites dinamicos de memoria ZFS ARC (flua)...\n")
	local raw_str = capture("sysctl -n hw.realmem")
	if raw_str == "" then raw_str = capture("sysctl -n hw.physmem") end
	local raw_bytes = tonumber(raw_str) or 0
	if raw_bytes <= 0 then
		io.write("  WARN Nao foi possivel detectar memoria fisica. Pulando ajuste.\n")
		return 0
	end

	local total_gb = math.max(1, math.floor(raw_bytes / 1073741824 + 0.5))
	local arc_max_gb = math.max(1, math.floor(total_gb * 3 / 8))
	local vm_mem_gb = math.max(1, math.floor(total_gb / 8))
	local host_mem_gb = math.max(1, total_gb - arc_max_gb - vm_mem_gb)

	local arc_max_bytes = arc_max_gb * 1073741824
	local arc_min_bytes = 1073741824
	if arc_max_bytes <= arc_min_bytes then arc_min_bytes = math.floor(arc_max_bytes / 2) end
	if arc_min_bytes > arc_max_bytes then arc_min_bytes = arc_max_bytes end

	io.write(string.format("  INFO RAM Total: %d GB\n", total_gb))
	io.write(string.format("  -> ZFS ARC Max: %d GB (%d bytes)\n", arc_max_gb, arc_max_bytes))
	io.write(string.format("  -> Host FreeBSD: %d GB\n", host_mem_gb))
	io.write(string.format("  -> Bhyve VM Guest: %d GB\n", vm_mem_gb))

	exec_argv({ "sysctl", string.format("vfs.zfs.arc.max=%d", arc_max_bytes) })
	exec_argv({ "sysctl", string.format("vfs.zfs.arc.min=%d", arc_min_bytes) })
	exec_argv({ "sysctl", "vfs.zfs.txg.timeout=10" })

	for _, cfg in ipairs({ "/etc/sysctl.conf", "/boot/loader.conf", "/boot/loader.conf.local" }) do
		scrub_file(cfg)
	end
	if lfs and path_exists("/boot/loader.conf.d") then
		for entry in lfs.dir("/boot/loader.conf.d") do
			if entry ~= "." and entry ~= ".." then scrub_file("/boot/loader.conf.d/" .. entry) end
		end
	end

	local block = string.format("vfs.zfs.arc.max=%d\nvfs.zfs.arc.min=%d\nvfs.zfs.txg.timeout=10\n", arc_max_bytes, arc_min_bytes)
	if not os.execute(string.format("printf %%s %s | %stee -a /etc/sysctl.conf >/dev/null", sh_quote(block), ELEVATE)) then
		io.stderr:write("  ERRO Falha ao persistir sysctl ZFS em /etc/sysctl.conf.\n")
		return 1
	end

	local pool = detect_zfs_pool()
	if pool ~= "" then
		if vm_mem_gb >= 1 then
			for _, conf in ipairs({ "/" .. pool .. "/vm/.templates/debian.conf", "/" .. pool .. "/vm/debian/debian.conf" }) do
				if path_exists(conf) then
					run_elev(string.format("sed -i '' 's/^memory=.*/memory=%dG/' %s", vm_mem_gb, sh_quote(conf)))
				end
			end
		end

		if os.execute("zpool list -H -o name " .. sh_quote(pool) .. " >/dev/null 2>&1") then
			if not os.execute("zfs list -H -o name " .. sh_quote(pool .. "/swap") .. " >/dev/null 2>&1") then
				io.write(string.format("  -> Provisionando zvol %s/swap (6 GB)...\n", pool))
				exec_argv({
					"zfs", "create", "-V", "6G",
					"-o", "org.freebsd:swap=on", "-o", "checksum=off", "-o", "compression=off",
					"-o", "dedup=off", "-o", "sync=disabled", "-o", "primarycache=none", "-o", "secondarycache=none",
					pool .. "/swap",
				})
			end
		end

		local zvol = "/dev/zvol/" .. pool .. "/swap"
		if path_exists(zvol) then
			local prop = capture("zfs get -H -o value org.freebsd:swap " .. sh_quote(pool .. "/swap"))
			local fstab_has = os.execute("awk -v z=" .. sh_quote(zvol) .. " '$1 == z { f=1 } END { exit !f }' /etc/fstab 2>/dev/null")
			if prop == "on" and fstab_has then
				run_elev("sed -i '' " .. sh_quote("\\|" .. zvol .. "|d") .. " /etc/fstab")
			elseif prop ~= "on" and not fstab_has then
				local line = zvol .. "\tnone\tswap\tsw\t0\t0\n"
				if not os.execute(string.format("printf %%s %s | %stee -a /etc/fstab >/dev/null", sh_quote(line), ELEVATE)) then
					io.stderr:write("  ERRO Falha ao persistir zvol em /etc/fstab.\n")
					return 1
				end
			end
			if not os.execute("swapinfo 2>/dev/null | awk -v z=" .. sh_quote(zvol) .. " '$1 == z { f=1 } END { exit !f }'") then
				exec_argv({ "swapon", zvol })
			end
		end
	end

	local need_pkg = not (
		os.execute("pkg info -e py-sysctl >/dev/null 2>&1")
		and os.execute("pkg info -e arc_summary >/dev/null 2>&1")
		and os.execute("pkg info -e zfs-stats >/dev/null 2>&1")
	)
	if need_pkg then
		io.write("==> Instalando utilitarios de diagnostico e py-sysctl...\n")
		exec_argv({ "pkg", "install", "-y", "devel/py-sysctl", "sysutils/arc_summary", "sysutils/zfs-stats" })
	end

	install_arcstat()
	io.write(string.format("  OK Limite superior do ARC configurado em %d GB!\n", arc_max_gb))
	return 0
end

os.exit(main(rawget(_G, "arg") or {}))
