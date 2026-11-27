#!/bin/sh
# Common helper library and CLI dispatcher for openwrt-passwall2-panel
# POSIX sh / BusyBox ash compatible

PW2_VERSION="1.0.0"
PW2_WWW_DIR="/www/pw2panel"
PW2_SESSION_DIR="${PW2_SESSION_DIR:-/tmp/pw2panel_sessions}"
PW2_RATELIMIT_DIR="${PW2_RATELIMIT_DIR:-/tmp/pw2panel_ratelimit}"
PW2_REPO_OWNER="Jk-z-Box"
PW2_REPO_NAME="openwrt-passwall2-panel"

pw2_uci_get() {
	local key="$1"
	local def="$2"
	local val=""
	if command -v uci >/dev/null 2>&1; then
		val="$(uci -q get "$key" 2>/dev/null || true)"
	fi
	if [ -n "$val" ]; then
		printf '%s' "$val"
	else
		printf '%s' "$def"
	fi
}

pw2_get_enabled() { pw2_uci_get "pw2panel.main.enabled" "1"; }
pw2_get_domain() { pw2_uci_get "pw2panel.main.domain" "op.passwall"; }
pw2_get_access_mode() { pw2_uci_get "pw2panel.main.access_mode" "alias"; }
pw2_get_alias_ip() { pw2_uci_get "pw2panel.main.alias_ip" "10.254.254.254"; }
pw2_get_port() { pw2_uci_get "pw2panel.main.port" "8088"; }
pw2_get_password_hash() { pw2_uci_get "pw2panel.main.password_hash" ""; }
pw2_get_session_ttl() { pw2_uci_get "pw2panel.main.session_ttl" "86400"; }

pw2_valid_domain() {
	local d="$1"
	[ -n "$d" ] || return 1
	[ "${#d}" -le 253 ] || return 1
	printf '%s' "$d" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$'
}

pw2_valid_ipv4() {
	local ip="$1"
	printf '%s' "$ip" | awk -F. '
		NF != 4 { exit 1 }
		{
			for (i = 1; i <= 4; i++) {
				if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1
			}
		}
	'
}

pw2_valid_port() {
	local p="$1"
	printf '%s' "$p" | grep -Eq '^[0-9]+$' || return 1
	[ "$p" -ge 1 ] && [ "$p" -le 65535 ]
}

pw2_rand_hex() {
	local bytes="${1:-8}"
	local out=""
	if [ -r /dev/urandom ]; then
		if command -v hexdump >/dev/null 2>&1; then
			out="$(hexdump -vn "$bytes" -e '1/1 "%02x"' /dev/urandom 2>/dev/null || true)"
		elif command -v od >/dev/null 2>&1; then
			out="$(dd if=/dev/urandom bs="$bytes" count=1 2>/dev/null | od -An -tx1 | tr -d ' \n' || true)"
		fi
	fi
	if [ -z "$out" ] && command -v openssl >/dev/null 2>&1; then
		out="$(openssl rand -hex "$bytes" 2>/dev/null || true)"
	fi
	if [ -z "$out" ]; then
		out="$(printf '%s%s' "$$" "$(date +%s 2>/dev/null || echo 12345)")"
	fi
	printf '%s' "$out"
}

pw2_digest() {
	local algo="$1"
	local input="$2"
	case "$algo" in
		sha256)
			if command -v sha256sum >/dev/null 2>&1; then
				printf '%s' "$input" | sha256sum | awk '{print $1}'
			elif command -v shasum >/dev/null 2>&1; then
				printf '%s' "$input" | shasum -a 256 | awk '{print $1}'
			elif command -v openssl >/dev/null 2>&1; then
				printf '%s' "$input" | openssl dgst -sha256 | awk '{print $NF}'
			else
				return 1
			fi
			;;
		md5)
			if command -v md5sum >/dev/null 2>&1; then
				printf '%s' "$input" | md5sum | awk '{print $1}'
			elif command -v md5 >/dev/null 2>&1; then
				printf '%s' "$input" | md5 -q
			elif command -v openssl >/dev/null 2>&1; then
				printf '%s' "$input" | openssl dgst -md5 | awk '{print $NF}'
			else
				return 1
			fi
			;;
		*)
			return 1
			;;
	esac
}

pw2_hash_password() {
	local password="$1"
	local salt=""
	local digest=""
	local algo=""
	salt="$(pw2_rand_hex 8)"
	if digest="$(pw2_digest sha256 "${salt}:${password}" 2>/dev/null)" && [ -n "$digest" ]; then
		algo="sha256"
	elif digest="$(pw2_digest md5 "${salt}:${password}" 2>/dev/null)" && [ -n "$digest" ]; then
		algo="md5"
	else
		return 1
	fi
	printf '%s$%s$%s' "$algo" "$salt" "$digest"
}

pw2_const_eq() {
	local a="$1"
	local b="$2"
	[ -n "$a" ] && [ -n "$b" ] || return 1
	[ "${#a}" -eq "${#b}" ] || return 1
	local i=1
	local len="${#a}"
	local diff=0
	local ca=""
	local cb=""
	while [ "$i" -le "$len" ]; do
		ca="$(printf '%s' "$a" | cut -c "$i")"
		cb="$(printf '%s' "$b" | cut -c "$i")"
		if [ "$ca" != "$cb" ]; then
			diff=1
		fi
		i=$((i + 1))
	done
	[ "$diff" -eq 0 ]
}

pw2_verify_password() {
	local password="$1"
	local stored="$2"
	[ -n "$password" ] && [ -n "$stored" ] || return 1
	local algo=""
	local rest=""
	local salt=""
	local expected=""
	local actual=""

	algo="${stored%%\$*}"
	rest="${stored#*\$}"
	[ "$algo" != "$stored" ] && [ -n "$rest" ] || return 1
	salt="${rest%%\$*}"
	expected="${rest#*\$}"
	[ "$salt" != "$rest" ] && [ -n "$salt" ] && [ -n "$expected" ] || return 1

	actual="$(pw2_digest "$algo" "${salt}:${password}" 2>/dev/null || true)"
	[ -n "$actual" ] || return 1
	pw2_const_eq "$actual" "$expected"
}

pw2_set_password() {
	local password="$1"
	local hash=""
	[ -n "$password" ] || return 1
	hash="$(pw2_hash_password "$password")" || return 1
	uci set "pw2panel.main.password_hash=$hash"
	uci commit pw2panel
	rm -rf "$PW2_SESSION_DIR"/* 2>/dev/null || true
	return 0
}

pw2_get_lan_dev() {
	local dev=""
	if [ -r /lib/functions/network.sh ]; then
		dev="$(
			. /lib/functions/network.sh
			network_get_device d lan >/dev/null 2>&1 && printf '%s' "$d"
		)" 2>/dev/null || true
	fi
	if [ -z "$dev" ]; then
		dev="$(uci -q get network.lan.device 2>/dev/null || true)"
	fi
	if [ -z "$dev" ]; then
		dev="$(uci -q get network.lan.ifname 2>/dev/null || true)"
		dev="${dev%% *}"
	fi
	if [ -z "$dev" ] && command -v ip >/dev/null 2>&1; then
		if ip link show br-lan >/dev/null 2>&1; then
			dev="br-lan"
		else
			dev="$(ip -4 route show 2>/dev/null | awk '/scope link/ {print $3; exit}')"
		fi
	fi
	printf '%s' "${dev:-br-lan}"
}

pw2_get_lan_ip() {
	local ip=""
	ip="$(uci -q get network.lan.ipaddr 2>/dev/null || true)"
	ip="${ip%%/*}"
	if [ -z "$ip" ] && command -v ip >/dev/null 2>&1; then
		local dev
		dev="$(pw2_get_lan_dev)"
		ip="$(ip -4 addr show dev "$dev" 2>/dev/null | awk '/inet / {print $2; exit}')"
		ip="${ip%%/*}"
	fi
	printf '%s' "${ip:-192.168.1.1}"
}

pw2_sync_dns() {
	command -v uci >/dev/null 2>&1 || return 0
	local enabled domain mode alias_ip target_ip
	enabled="$(pw2_get_enabled)"
	if [ "$enabled" != "1" ]; then
		pw2_clean_dns
		return 0
	fi
	domain="$(pw2_get_domain)"
	mode="$(pw2_get_access_mode)"
	alias_ip="$(pw2_get_alias_ip)"
	if [ "$mode" = "alias" ]; then
		target_ip="$alias_ip"
	else
		target_ip="$(pw2_get_lan_ip)"
	fi
	uci -q delete dhcp.pw2panel >/dev/null 2>&1 || true
	uci set dhcp.pw2panel='domain'
	uci set "dhcp.pw2panel.name=$domain"
	uci set "dhcp.pw2panel.ip=$target_ip"
	uci commit dhcp
	if [ -x /etc/init.d/dnsmasq ]; then
		/etc/init.d/dnsmasq restart >/dev/null 2>&1 || /etc/init.d/dnsmasq reload >/dev/null 2>&1 || true
	fi
	killall -HUP dnsmasq_default >/dev/null 2>&1 || true
}

pw2_clean_dns() {
	command -v uci >/dev/null 2>&1 || return 0
	if uci -q get dhcp.pw2panel >/dev/null 2>&1; then
		uci -q delete dhcp.pw2panel >/dev/null 2>&1 || true
		uci commit dhcp
		if [ -x /etc/init.d/dnsmasq ]; then
			/etc/init.d/dnsmasq restart >/dev/null 2>&1 || /etc/init.d/dnsmasq reload >/dev/null 2>&1 || true
		fi
		killall -HUP dnsmasq_default >/dev/null 2>&1 || true
	fi
}

pw2_ensure_firewall_include() {
	command -v uci >/dev/null 2>&1 || return 0
	uci -q delete firewall.pw2panel >/dev/null 2>&1 || true
	uci set firewall.pw2panel='include'
	uci set firewall.pw2panel.type='script'
	uci set firewall.pw2panel.path='/usr/lib/pw2panel/firewall.sh'
	uci set firewall.pw2panel.reload='1'
	uci set firewall.pw2panel.fw4_compatible='1'
	uci commit firewall
}

pw2_remove_firewall_include() {
	command -v uci >/dev/null 2>&1 || return 0
	if uci -q get firewall.pw2panel >/dev/null 2>&1; then
		uci -q delete firewall.pw2panel >/dev/null 2>&1 || true
		uci commit firewall
	fi
}

pw2_clean_firewall() {
	local lan_dev alias_ip
	lan_dev="$(pw2_get_lan_dev)"
	alias_ip="$(pw2_get_alias_ip)"

	if command -v nft >/dev/null 2>&1; then
		nft delete table inet pw2panel >/dev/null 2>&1 || true
	fi
	if command -v iptables >/dev/null 2>&1; then
		while iptables -t nat -C PREROUTING -j PW2PANEL >/dev/null 2>&1; do
			iptables -t nat -D PREROUTING -j PW2PANEL >/dev/null 2>&1 || break
		done
		iptables -t nat -F PW2PANEL >/dev/null 2>&1 || true
		iptables -t nat -X PW2PANEL >/dev/null 2>&1 || true
		while iptables -t nat -C OUTPUT -j PW2PANEL_OUT >/dev/null 2>&1; do
			iptables -t nat -D OUTPUT -j PW2PANEL_OUT >/dev/null 2>&1 || break
		done
		iptables -t nat -F PW2PANEL_OUT >/dev/null 2>&1 || true
		iptables -t nat -X PW2PANEL_OUT >/dev/null 2>&1 || true
		while iptables -C INPUT -j PW2PANEL_IN >/dev/null 2>&1; do
			iptables -D INPUT -j PW2PANEL_IN >/dev/null 2>&1 || break
		done
		iptables -F PW2PANEL_IN >/dev/null 2>&1 || true
		iptables -X PW2PANEL_IN >/dev/null 2>&1 || true
	fi
	if command -v ip >/dev/null 2>&1 && [ -n "$lan_dev" ] && [ -n "$alias_ip" ]; then
		ip addr del "${alias_ip}/32" dev "$lan_dev" >/dev/null 2>&1 || true
	fi
}

pw2_apply_firewall() {
	local enabled mode alias_ip port lan_dev
	enabled="$(pw2_get_enabled)"
	pw2_clean_firewall
	[ "$enabled" = "1" ] || return 0

	mode="$(pw2_get_access_mode)"
	alias_ip="$(pw2_get_alias_ip)"
	port="$(pw2_get_port)"
	lan_dev="$(pw2_get_lan_dev)"

	pw2_ensure_firewall_include

	if [ "$mode" = "alias" ]; then
		if command -v ip >/dev/null 2>&1 && [ -n "$lan_dev" ] && [ -n "$alias_ip" ]; then
			ip addr replace "${alias_ip}/32" dev "$lan_dev" >/dev/null 2>&1 || true
		fi
		if command -v nft >/dev/null 2>&1; then
			nft -f - >/dev/null 2>&1 <<EOF
table inet pw2panel {
	chain prerouting {
		type nat hook prerouting priority dstnat - 10; policy accept;
		iifname "$lan_dev" ip daddr $alias_ip tcp dport 80 redirect to :$port
	}
	chain output {
		type nat hook output priority -100; policy accept;
		ip daddr $alias_ip tcp dport 80 redirect to :$port
	}
	chain input {
		type filter hook input priority filter - 10; policy accept;
		iifname "$lan_dev" tcp dport $port accept
	}
}
EOF
		elif command -v iptables >/dev/null 2>&1; then
			iptables -t nat -N PW2PANEL >/dev/null 2>&1 || iptables -t nat -F PW2PANEL >/dev/null 2>&1
			iptables -t nat -A PW2PANEL -i "$lan_dev" -d "$alias_ip" -p tcp --dport 80 -j REDIRECT --to-ports "$port" >/dev/null 2>&1 || true
			iptables -t nat -I PREROUTING 1 -j PW2PANEL >/dev/null 2>&1 || true

			iptables -t nat -N PW2PANEL_OUT >/dev/null 2>&1 || iptables -t nat -F PW2PANEL_OUT >/dev/null 2>&1
			iptables -t nat -A PW2PANEL_OUT -d "$alias_ip" -p tcp --dport 80 -j REDIRECT --to-ports "$port" >/dev/null 2>&1 || true
			iptables -t nat -I OUTPUT 1 -j PW2PANEL_OUT >/dev/null 2>&1 || true

			iptables -N PW2PANEL_IN >/dev/null 2>&1 || iptables -F PW2PANEL_IN >/dev/null 2>&1
			iptables -A PW2PANEL_IN -i "$lan_dev" -p tcp --dport "$port" -j ACCEPT >/dev/null 2>&1 || true
			iptables -I INPUT 1 -j PW2PANEL_IN >/dev/null 2>&1 || true
		fi
	else
		if command -v nft >/dev/null 2>&1; then
			nft -f - >/dev/null 2>&1 <<EOF
table inet pw2panel {
	chain input {
		type filter hook input priority filter - 10; policy accept;
		iifname "$lan_dev" tcp dport $port accept
	}
}
EOF
		elif command -v iptables >/dev/null 2>&1; then
			iptables -N PW2PANEL_IN >/dev/null 2>&1 || iptables -F PW2PANEL_IN >/dev/null 2>&1
			iptables -A PW2PANEL_IN -i "$lan_dev" -p tcp --dport "$port" -j ACCEPT >/dev/null 2>&1 || true
			iptables -I INPUT 1 -j PW2PANEL_IN >/dev/null 2>&1 || true
		fi
	fi
}

pw2_is_running() {
	if command -v pgrep >/dev/null 2>&1; then
		pgrep -f "$PW2_WWW_DIR" >/dev/null 2>&1 && return 0
	fi
	ps w 2>/dev/null | grep -v grep | grep -q "$PW2_WWW_DIR" >/dev/null 2>&1 && return 0
	ps 2>/dev/null | grep -v grep | grep -q "$PW2_WWW_DIR" >/dev/null 2>&1 && return 0
	return 1
}

pw2_passwall2_installed() {
	[ -f /etc/config/passwall2 ] || [ -x /etc/init.d/passwall2 ]
}

pw2_passwall2_running() {
	if [ -x /bin/busybox ]; then
		/bin/busybox top -bn1 2>/dev/null | grep -v 'grep' | grep '/passwall2/bin/' | grep -Eq '/acl_default\.json|/acl/default/global\.json' >/dev/null 2>&1 && return 0
	fi
	ps w 2>/dev/null | grep -v 'grep' | grep '/passwall2/bin/' | grep -Eq '/acl_default\.json|/acl/default/global\.json' >/dev/null 2>&1 && return 0
	ps w 2>/dev/null | grep -v 'grep' | grep -Eq '/tmp/etc/passwall2/bin/(xray|sing-box|ss-|trojan|hysteria)' >/dev/null 2>&1 && return 0
	ps 2>/dev/null | grep -v 'grep' | grep -Eq '/tmp/etc/passwall2/bin/(xray|sing-box|ss-|trojan|hysteria)' >/dev/null 2>&1 && return 0
	return 1
}

pw2_get_access_url() {
	local domain mode port
	domain="$(pw2_get_domain)"
	mode="$(pw2_get_access_mode)"
	port="$(pw2_get_port)"
	if [ "$mode" = "alias" ]; then
		printf 'http://%s' "$domain"
	else
		printf 'http://%s:%s' "$domain" "$port"
	fi
}

pw2_get_backup_url() {
	local lan_ip port
	lan_ip="$(pw2_get_lan_ip)"
	port="$(pw2_get_port)"
	printf 'http://%s:%s' "$lan_ip" "$port"
}

pw2_json_escape() {
	printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/	/\\t/g' | tr -d '\r\n'
}

pw2_status_json() {
	local running="false"
	local pw2_running="false"
	local pw2_installed="false"
	local enabled domain mode alias_ip port lan_ip url backup_url
	pw2_is_running && running="true"
	pw2_passwall2_installed && pw2_installed="true"
	pw2_passwall2_running && pw2_running="true"
	enabled="$(pw2_get_enabled)"
	domain="$(pw2_get_domain)"
	mode="$(pw2_get_access_mode)"
	alias_ip="$(pw2_get_alias_ip)"
	port="$(pw2_get_port)"
	lan_ip="$(pw2_get_lan_ip)"
	url="$(pw2_get_access_url)"
	backup_url="$(pw2_get_backup_url)"

	printf '{"running":%s,"enabled":%s,"domain":"%s","access_mode":"%s","alias_ip":"%s","port":%s,"lan_ip":"%s","url":"%s","backup_url":"%s","passwall2_installed":%s,"passwall2_running":%s,"version":"%s"}\n' \
		"$running" \
		"$( [ "$enabled" = "1" ] && echo true || echo false )" \
		"$(pw2_json_escape "$domain")" \
		"$(pw2_json_escape "$mode")" \
		"$(pw2_json_escape "$alias_ip")" \
		"$port" \
		"$(pw2_json_escape "$lan_ip")" \
		"$(pw2_json_escape "$url")" \
		"$(pw2_json_escape "$backup_url")" \
		"$pw2_installed" \
		"$pw2_running" \
		"$PW2_VERSION"
}

# Allow direct invocation as a CLI helper
case "${0##*/}" in
	common.sh)
		cmd="$1"
		shift || true
		case "$cmd" in
			hash_password)
				pw2_hash_password "$1"
				;;
			verify_password)
				pw2_verify_password "$1" "$2"
				;;
			set_password)
				pw2_set_password "$1"
				;;
			sync_dns)
				pw2_sync_dns
				;;
			clean_dns)
				pw2_clean_dns
				;;
			apply_firewall)
				pw2_apply_firewall
				;;
			clean_firewall)
				pw2_clean_firewall
				;;
			status_json)
				pw2_status_json
				;;
			*)
				echo "Usage: $0 {hash_password|verify_password|set_password|sync_dns|clean_dns|apply_firewall|clean_firewall|status_json}" >&2
				exit 1
				;;
		esac
		;;
esac
