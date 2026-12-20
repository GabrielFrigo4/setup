#!/usr/libexec/flua
-- ----------------------------------------------------------------
-- Recipe: ZFS ARC Dynamic Memory Limiter & Host/VM Tuning (flua)
-- ----------------------------------------------------------------

local function require_optional(name)
	local ok, mod = pcall(require, name)
	return ok and mod or nil
end

local lfs = require_optional("lfs")
local stat_mod = require_optional("posix.sys.stat")
local unistd = require_optional("posix.unistd")

local function is_root()
	if unistd and type(unistd.geteuid) == "function" then
		return unistd.geteuid() == 0
	end
	local p = io.popen("id -u 2>/dev/null")
	if not p then
		return false
	end
	local out = (p:read("*a") or ""):match("%d+")
	p:close()
	return out == "0"
end

local function detect_elevate()
	if is_root() then
		return ""
	end
	local env_el = os.getenv("ELEVATE")
	if env_el and env_el ~= "" then
		return env_el .. " "
	end
	if os.execute("command -v doas >/dev/null 2>&1") then
		return "doas "
	end
	if os.execute("command -v sudo >/dev/null 2>&1") then
		return "sudo "
	end
	return ""
end

local ELEVATE = detect_elevate()

local function sh_quote(s)
	return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function capture(cmd)
	local p = io.popen(cmd .. " 2>/dev/null")
	if not p then
		return ""
	end
	local out = p:read("*a") or ""
	p:close()
	return out:match("^%s*(.-)%s*$") or ""
end

local function run_elev(cmd)
	return os.execute(ELEVATE .. cmd .. " >/dev/null 2>&1")
end

local function path_exists(path)
	if stat_mod and type(stat_mod.stat) == "function" then
		return stat_mod.stat(path) ~= nil
	end
	if lfs and type(lfs.attributes) == "function" then
		return lfs.attributes(path) ~= nil
	end
	local f = io.open(path, "r")
	if f then
		f:close()
		return true
	end
	return false
end

local function detect_zfs_pool()
	local env_pool = os.getenv("ZFS_POOL")
	if env_pool and env_pool ~= "" then
		return env_pool
	end
	local first = capture("zpool list -H -o name"):match("([^\n]+)")
	return first or ""
end

local function scrub_file(path)
	if path_exists(path) then
		run_elev("sed -i '' -e '/#.*ZFS ARC/d' -e '/vfs\\.zfs\\.arc/d' -e '/vfs\\.zfs\\.txg/d' " .. sh_quote(path))
	end
end

local function main()
	io.write("==> Calculando limites dinamicos de memoria ZFS ARC (flua)...\n")
	local raw_str = capture("sysctl -n hw.realmem")
	if raw_str == "" then
		raw_str = capture("sysctl -n hw.physmem")
	end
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
	if arc_max_bytes <= arc_min_bytes then
		arc_min_bytes = math.floor(arc_max_bytes / 2)
	end
	if arc_min_bytes > arc_max_bytes then
		arc_min_bytes = arc_max_bytes
	end

	io.write(string.format("  INFO RAM Total: %d GB\n", total_gb))
	io.write(string.format("  -> ZFS ARC Max: %d GB (%d bytes)\n", arc_max_gb, arc_max_bytes))
	io.write(string.format("  -> Host FreeBSD: %d GB\n", host_mem_gb))
	io.write(string.format("  -> Bhyve VM Guest: %d GB\n", vm_mem_gb))

	run_elev(string.format("sysctl vfs.zfs.arc.max=%d", arc_max_bytes))
	run_elev(string.format("sysctl vfs.zfs.arc.min=%d", arc_min_bytes))
	run_elev("sysctl vfs.zfs.txg.timeout=10")

	for _, cfg in ipairs({ "/etc/sysctl.conf", "/boot/loader.conf", "/boot/loader.conf.local" }) do
		scrub_file(cfg)
	end
	if lfs and path_exists("/boot/loader.conf.d") then
		for entry in lfs.dir("/boot/loader.conf.d") do
			if entry ~= "." and entry ~= ".." then
				scrub_file("/boot/loader.conf.d/" .. entry)
			end
		end
	end

	if path_exists("/etc/sysctl.conf") then
		local block = string.format(
			"vfs.zfs.arc.max=%d\nvfs.zfs.arc.min=%d\nvfs.zfs.txg.timeout=10\n",
			arc_max_bytes,
			arc_min_bytes
		)
		local cmd = string.format("printf %%s %s | %stee -a /etc/sysctl.conf >/dev/null", sh_quote(block), ELEVATE)
		os.execute(cmd)
	end

	local pool = detect_zfs_pool()
	if vm_mem_gb >= 1 and pool ~= "" then
		for _, conf in ipairs({ "/" .. pool .. "/vm/.templates/debian.conf", "/" .. pool .. "/vm/debian/debian.conf" }) do
			if path_exists(conf) then
				run_elev(string.format("sed -i '' 's/^memory=.*/memory=%dG/' %s", vm_mem_gb, sh_quote(conf)))
			end
		end
	end

	if pool ~= "" and os.execute("zpool list -H -o name " .. sh_quote(pool) .. " >/dev/null 2>&1") then
		if not os.execute("zfs list -H -o name " .. sh_quote(pool .. "/swap") .. " >/dev/null 2>&1") then
			io.write(string.format("  -> Provisionando zvol %s/swap (6 GB)...\n", pool))
			run_elev(
				"zfs create -V 6G -o org.freebsd:swap=on -o checksum=off -o compression=off -o dedup=off -o sync=disabled -o primarycache=none -o secondarycache=none "
					.. sh_quote(pool .. "/swap")
			)
		end
	end

	local zvol = "/dev/zvol/" .. pool .. "/swap"
	if pool ~= "" and path_exists(zvol) then
		local prop = capture("zfs get -H -o value org.freebsd:swap " .. sh_quote(pool .. "/swap"))
		local fstab_has = os.execute("grep -q " .. sh_quote(zvol) .. " /etc/fstab 2>/dev/null")
		if prop == "on" and fstab_has then
			run_elev("sed -i '' " .. sh_quote("\\|" .. zvol .. "|d") .. " /etc/fstab")
		elseif prop ~= "on" and not fstab_has then
			local line = zvol .. "\tnone\tswap\tsw\t0\t0\n"
			os.execute(string.format("printf %%s %s | %stee -a /etc/fstab >/dev/null", sh_quote(line), ELEVATE))
		end
		if not os.execute("swapinfo 2>/dev/null | grep -q " .. sh_quote(zvol)) then
			run_elev("swapon " .. sh_quote(zvol))
		end
	end

	local need_pkg = not (
		os.execute("pkg info -e py-sysctl >/dev/null 2>&1")
		and os.execute("pkg info -e arc_summary >/dev/null 2>&1")
		and os.execute("pkg info -e zfs-stats >/dev/null 2>&1")
	)
	if need_pkg then
		io.write("==> Instalando utilitarios de diagnostico e py-sysctl...\n")
		run_elev("pkg install -y devel/py-sysctl sysutils/arc_summary sysutils/zfs-stats")
	end

	if not path_exists("/usr/local/bin/arcstat") and os.execute("command -v fetch >/dev/null 2>&1") then
		io.write("  -> Instalando arcstat OpenZFS...\n")
		os.execute(
			"fetch -qo - https://raw.githubusercontent.com/openzfs/zfs/master/cmd/arcstat/arcstat.in 2>/dev/null | sed 's|@PYTHON_SHEBANG@|#!/usr/bin/env python3|g' | "
				.. ELEVATE
				.. "tee /usr/local/bin/arcstat >/dev/null 2>&1"
		)
		run_elev("chmod 0755 /usr/local/bin/arcstat")
	end

	io.write(string.format("  OK Limite superior do ARC configurado em %d GB!\n", arc_max_gb))
	return 0
end

os.exit(main())
