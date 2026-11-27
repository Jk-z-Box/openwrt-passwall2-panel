#!/bin/sh
# One-click interactive installer for openwrt-passwall2-panel
# POSIX sh / BusyBox ash compatible

set -e

REPO_OWNER="Jk-z-Box"
REPO_NAME="openwrt-passwall2-panel"
TARBALL_URL="https://codeload.github.com/${REPO_OWNER}/${REPO_NAME}/tar.gz/refs/heads/main"
TMP_DIR="/tmp/pw2panel_install_$$"

MODE="install"
case "${1:-}" in
	--update|-u) MODE="update" ;;
	--uninstall) MODE="uninstall" ;;
	--help|-h)
		echo "Usage: $0 [--update|--uninstall]"
		exit 0
		;;
esac

cleanup() {
	rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

info() { printf '\033[36m[INFO]\033[0m %s\n' "$1"; }
ok()   { printf '\033[32m[OK]\033[0m %s\n' "$1"; }
warn() { printf '\033[33m[WARN]\033[0m %s\n' "$1"; }
err()  { printf '\033[31m[ERR]\033[0m %s\n' "$1" >&2; }

tty_read() {
	local var_name="$1"
	local val=""
	if [ -r /dev/tty ]; then
		IFS= read -r val </dev/tty || true
	else
		IFS= read -r val || true
	fi
	eval "$var_name=\$val"
}

tty_read_secret() {
	local prompt="$1"
	local val=""
	printf '%s' "$prompt" >&2
	if [ -r /dev/tty ] && command -v stty >/dev/null 2>&1; then
		stty -echo </dev/tty 2>/dev/null || true
		IFS= read -r val </dev/tty || true
		stty echo </dev/tty 2>/dev/null || true
		printf '\n' >&2
	elif [ -r /dev/tty ]; then
		IFS= read -r val </dev/tty || true
		printf '\n' >&2
	else
		IFS= read -r val || true
		printf '\n' >&2
	fi
	printf '%s' "$val"
}

download_file() {
	local url="$1"
	local dest="$2"
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL "$url" -o "$dest"
	elif command -v wget >/dev/null 2>&1; then
		wget -qO "$dest" "$url"
	elif command -v uclient-fetch >/dev/null 2>&1; then
		uclient-fetch -qO "$dest" "$url"
	else
		return 1
	fi
}

if [ "$(id -u)" -ne 0 ]; then
	err "请使用 root 用户运行本安装脚本。"
	exit 1
fi

if [ "$MODE" = "uninstall" ]; then
	if [ -x /usr/bin/pw2 ]; then
		exec /usr/bin/pw2 uninstall
	else
		err "未检测到已安装的 pw2panel。"
		exit 1
	fi
fi

for cmd in uci uhttpd tar; do
	if ! command -v "$cmd" >/dev/null 2>&1; then
		err "缺少必要系统组件: $cmd (请在 OpenWrt 系统中运行)"
		exit 1
	fi
done

if [ ! -f /etc/config/passwall2 ] && [ ! -x /etc/init.d/passwall2 ]; then
	warn "未检测到 PassWall 2 (/etc/config/passwall2)，快捷面板依赖 PassWall 2。"
	if [ "$MODE" = "install" ]; then
		printf "是否仍继续安装快捷面板？[y/N]: "
		ans=""
		tty_read ans
		case "$ans" in
			y|Y|yes|YES) ;;
			*) info "已取消安装。"; exit 0 ;;
		esac
	fi
fi

# Locate source files (local checkout or download tarball)
SRC_DIR=""
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || true)"
if [ -n "$SCRIPT_DIR" ] && [ -d "$SCRIPT_DIR/files/www/pw2panel" ]; then
	SRC_DIR="$SCRIPT_DIR/files"
	info "检测到本地项目文件，使用本地源文件部署..."
else
	mkdir -p "$TMP_DIR"
	TAR_PATH="$TMP_DIR/repo.tar.gz"
	info "正在从 GitHub 下载最新安装包..."
	if ! download_file "$TARBALL_URL" "$TAR_PATH"; then
		err "下载失败: $TARBALL_URL"
		exit 1
	fi
	tar -xzf "$TAR_PATH" -C "$TMP_DIR"
	SRC_DIR="$(find "$TMP_DIR" -maxdepth 2 -type d -name files | head -n 1)"
	if [ -z "$SRC_DIR" ] || [ ! -d "$SRC_DIR/www/pw2panel" ]; then
		err "安装包解压异常，未找到 files 目录。"
		exit 1
	fi
fi

# Stop existing service before copying files
if [ -x /etc/init.d/pw2panel ]; then
	/etc/init.d/pw2panel stop >/dev/null 2>&1 || true
fi

info "正在安装核心面板文件..."
mkdir -p /www/pw2panel/cgi-bin /usr/lib/pw2panel /etc/init.d /etc/config /usr/bin
cp -f "$SRC_DIR/www/pw2panel/index.html" /www/pw2panel/index.html
cp -f "$SRC_DIR/www/pw2panel/cgi-bin/api" /www/pw2panel/cgi-bin/api
cp -f "$SRC_DIR/usr/lib/pw2panel/common.sh" /usr/lib/pw2panel/common.sh
cp -f "$SRC_DIR/usr/lib/pw2panel/firewall.sh" /usr/lib/pw2panel/firewall.sh
cp -f "$SRC_DIR/etc/init.d/pw2panel" /etc/init.d/pw2panel
cp -f "$SRC_DIR/usr/bin/pw2" /usr/bin/pw2

chmod 644 /www/pw2panel/index.html
chmod 755 /www/pw2panel/cgi-bin/api /usr/lib/pw2panel/common.sh /usr/lib/pw2panel/firewall.sh /etc/init.d/pw2panel /usr/bin/pw2

if [ ! -f /etc/config/pw2panel ]; then
	cp -f "$SRC_DIR/etc/config/pw2panel" /etc/config/pw2panel
	chmod 600 /etc/config/pw2panel
fi

# Detect LuCI generation and install matching menu
if [ -d /usr/share/luci/menu.d ] && [ -f /www/luci-static/resources/luci.js ]; then
	info "检测到新版 JS LuCI，安装现代版管理菜单..."
	# Remove legacy Lua files if present to avoid duplicate menus
	rm -f /usr/lib/lua/luci/controller/pw2panel.lua /usr/lib/lua/luci/model/cbi/pw2panel.lua
	rm -rf /usr/lib/lua/luci/view/pw2panel

	mkdir -p /usr/share/luci/menu.d /usr/share/rpcd/acl.d /usr/libexec/rpcd /www/luci-static/resources/view/pw2panel
	cp -f "$SRC_DIR/usr/share/luci/menu.d/luci-app-pw2panel.json" /usr/share/luci/menu.d/luci-app-pw2panel.json
	cp -f "$SRC_DIR/usr/share/rpcd/acl.d/luci-app-pw2panel.json" /usr/share/rpcd/acl.d/luci-app-pw2panel.json
	cp -f "$SRC_DIR/usr/libexec/rpcd/pw2panel" /usr/libexec/rpcd/pw2panel
	cp -f "$SRC_DIR/www/luci-static/resources/view/pw2panel/index.js" /www/luci-static/resources/view/pw2panel/index.js
	chmod 755 /usr/libexec/rpcd/pw2panel
elif [ -d /usr/lib/lua/luci ]; then
	info "检测到经典 Lua LuCI，安装兼容版管理菜单..."
	rm -f /usr/share/luci/menu.d/luci-app-pw2panel.json /usr/share/rpcd/acl.d/luci-app-pw2panel.json /usr/libexec/rpcd/pw2panel
	rm -rf /www/luci-static/resources/view/pw2panel

	mkdir -p /usr/lib/lua/luci/controller /usr/lib/lua/luci/model/cbi /usr/lib/lua/luci/view/pw2panel
	cp -f "$SRC_DIR/usr/lib/lua/luci/controller/pw2panel.lua" /usr/lib/lua/luci/controller/pw2panel.lua
	cp -f "$SRC_DIR/usr/lib/lua/luci/model/cbi/pw2panel.lua" /usr/lib/lua/luci/model/cbi/pw2panel.lua
	cp -f "$SRC_DIR/usr/lib/lua/luci/view/pw2panel/status.htm" /usr/lib/lua/luci/view/pw2panel/status.htm
else
	warn "未检测到 LuCI 目录，跳过 LuCI 菜单安装（独立快捷面板与 pw2 命令仍可正常使用）。"
fi

# Load helper functions
. /usr/lib/pw2panel/common.sh

GENERATED_PW=""
if [ "$MODE" = "install" ]; then
	printf '\n================================================\n'
	printf '  PassWall 2 快捷管理面板 - 初始化配置\n'
	printf '================================================\n'

	# 1. Management password
	while true; do
		pw1="$(tty_read_secret "1. 请设置面板管理密码 (至少4位，直接回车自动生成随机密码): ")"
		if [ -z "$pw1" ]; then
			GENERATED_PW="$(pw2_rand_hex 5)"
			pw1="$GENERATED_PW"
			info "已自动生成管理密码: $GENERATED_PW"
			break
		fi
		if [ "${#pw1}" -lt 4 ]; then
			warn "密码长度不能少于 4 位，请重新输入。"
			continue
		fi
		pw2="$(tty_read_secret "   请再次确认管理密码: ")"
		if [ "$pw1" != "$pw2" ]; then
			warn "两次输入的密码不一致，请重新输入。"
			continue
		fi
		break
	done
	pw2_set_password "$pw1"

	# 2. Shortcut domain
	while true; do
		printf "2. 请设置快捷访问域名 [默认 op.passwall]: "
		in_domain=""
		tty_read in_domain
		in_domain="${in_domain:-op.passwall}"
		if pw2_valid_domain "$in_domain"; then
			uci set "pw2panel.main.domain=$in_domain"
			break
		fi
		warn "域名格式不合法，请重新输入。"
	done

	# 3. Access mode
	printf "3. 请选择快捷域名访问模式:\n"
	printf "   [1] 免端口模式: http://%s (推荐，通过虚拟别名 IP 转发 80 端口，不与 LuCI 冲突)\n" "$in_domain"
	printf "   [2] 独立端口模式: http://%s:端口\n" "$in_domain"
	printf "   请选择 [1/2，默认 1]: "
	in_mode=""
	tty_read in_mode
	if [ "$in_mode" = "2" ]; then
		uci set pw2panel.main.access_mode='port'
	else
		uci set pw2panel.main.access_mode='alias'
	fi

	# 4. Listen port
	while true; do
		printf "4. 请设置独立面板监听端口 [默认 8088]: "
		in_port=""
		tty_read in_port
		in_port="${in_port:-8088}"
		if pw2_valid_port "$in_port"; then
			uci set "pw2panel.main.port=$in_port"
			break
		fi
		warn "端口无效 (1-65535)，请重新输入。"
	done

	# 5. Alias IP when alias mode
	if [ "$(uci -q get pw2panel.main.access_mode)" = "alias" ]; then
		while true; do
			printf "5. 请设置虚拟别名 IP [默认 10.254.254.254]: "
			in_alias=""
			tty_read in_alias
			in_alias="${in_alias:-10.254.254.254}"
			if pw2_valid_ipv4 "$in_alias"; then
				uci set "pw2panel.main.alias_ip=$in_alias"
				break
			fi
			warn "IPv4 地址格式无效，请重新输入。"
		done
	fi

	uci set pw2panel.main.enabled='1'
	uci commit pw2panel
fi

# Refresh LuCI cache & rpcd
rm -rf /tmp/luci-*
[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1 || true

# Enable and start service
/etc/init.d/pw2panel enable >/dev/null 2>&1 || true
if [ "$(pw2_get_enabled)" = "1" ]; then
	/etc/init.d/pw2panel restart >/dev/null 2>&1 || /etc/init.d/pw2panel start
else
	pw2_sync_dns
fi

printf '\n================================================\n'
ok "PassWall 2 快捷管理面板 $( [ "$MODE" = "update" ] && echo "更新" || echo "安装" )成功！"
printf '================================================\n'
printf "  快捷访问地址 : %s\n" "$(pw2_get_access_url)"
printf "  备用访问地址 : %s\n" "$(pw2_get_backup_url)"
if [ -n "$GENERATED_PW" ]; then
	printf "  随机管理密码 : %s  (请妥善保存，或随时用 pw2 passwd 修改)\n" "$GENERATED_PW"
fi
printf "  LuCI 菜单    : 服务 -> PassWall2 快捷面板\n"
printf "  终端快捷指令 : pw2\n"
printf '================================================\n'
