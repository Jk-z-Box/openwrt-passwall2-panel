-- Legacy Lua LuCI CBI model for openwrt-passwall2-panel
local m, s, o

m = Map("pw2panel", translate("PassWall2 快捷面板"),
	translate("为 PassWall2 提供免登录 OpenWrt 的独立快捷 Web 管理界面（支持自定义域名与命令行 pw2 管理）。"))

m:section(SimpleSection).template = "pw2panel/status"

s = m:section(NamedSection, "main", "pw2panel", translate("基础配置"))
s.anonymous = false
s.addremove = false

o = s:option(Flag, "enabled", translate("启用快捷面板"))
o.rmempty = false

o = s:option(Value, "domain", translate("快捷域名"))
o.default = "op.passwall"
o.rmempty = false

o = s:option(ListValue, "access_mode", translate("访问模式"))
o:value("alias", translate("免端口访问 (http://域名)"))
o:value("port", translate("独立端口访问 (http://域名:端口)"))
o.default = "alias"

o = s:option(Value, "alias_ip", translate("虚拟别名 IP"))
o.default = "10.254.254.254"
o.datatype = "ip4addr"
o:depends("access_mode", "alias")

o = s:option(Value, "port", translate("监听端口"))
o.default = "8088"
o.datatype = "port"
o.rmempty = false

o = s:option(Value, "session_ttl", translate("会话有效期 (秒)"))
o.default = "86400"
o.datatype = "uinteger"

function m.on_after_commit(self)
	luci.sys.call("sh /usr/lib/pw2panel/common.sh sync_dns >/dev/null 2>&1")
	local enabled = self.uci:get("pw2panel", "main", "enabled") or "1"
	if enabled == "1" then
		luci.sys.call("/etc/init.d/pw2panel enable >/dev/null 2>&1")
		luci.sys.call("/etc/init.d/pw2panel restart >/dev/null 2>&1")
	else
		luci.sys.call("/etc/init.d/pw2panel stop >/dev/null 2>&1")
	end
end

return m
