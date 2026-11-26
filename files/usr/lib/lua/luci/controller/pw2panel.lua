-- Legacy Lua LuCI controller for openwrt-passwall2-panel (OpenWrt 19.07 / LEDE)
module("luci.controller.pw2panel", package.seeall)

function index()
	if not nixio.fs.access("/etc/config/pw2panel") then
		return
	end
	entry({"admin", "services", "pw2panel"}, cbi("pw2panel"), _("PassWall2 快捷面板"), 60).dependent = true
	entry({"admin", "services", "pw2panel", "status"}, call("action_status")).leaf = true
	entry({"admin", "services", "pw2panel", "service"}, call("action_service")).leaf = true
	entry({"admin", "services", "pw2panel", "set_password"}, call("action_set_password")).leaf = true
end

local function write_json(data)
	local http = require "luci.http"
	local json = require "luci.jsonc"
	http.prepare_content("application/json")
	http.write(json.stringify(data or {}))
end

local function shell_quote(s)
	return "'" .. tostring(s or ""):gsub("'", "'\\''") .. "'"
end

function action_status()
	local http = require "luci.http"
	local out = luci.sys.exec("sh /usr/lib/pw2panel/common.sh status_json 2>/dev/null")
	http.prepare_content("application/json")
	http.write(out ~= "" and out or "{}")
end

function action_service()
	local http = require "luci.http"
	local op = http.formvalue("op") or ""
	if op == "start" or op == "stop" or op == "restart" then
		luci.sys.call("/etc/init.d/pw2panel " .. op .. " >/dev/null 2>&1")
		write_json({ ok = true, op = op })
	else
		write_json({ ok = false, error = "invalid op" })
	end
end

function action_set_password()
	local http = require "luci.http"
	local pw = http.formvalue("password") or ""
	if #pw < 4 then
		write_json({ ok = false, error = "密码长度不能少于 4 位" })
		return
	end
	local code = luci.sys.call("sh /usr/lib/pw2panel/common.sh set_password " .. shell_quote(pw) .. " >/dev/null 2>&1")
	write_json({ ok = (code == 0) })
end
