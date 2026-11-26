#!/bin/sh
# Firewall reload hook for openwrt-passwall2-panel

. /usr/lib/pw2panel/common.sh

if [ "$(pw2_get_enabled)" = "1" ] && pw2_is_running; then
	pw2_apply_firewall
else
	pw2_clean_firewall
fi
