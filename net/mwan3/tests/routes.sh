#!/bin/sh
# Run with BusyBox ash. No routing privileges or live network required.
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd) || exit 1
IPKG_INSTROOT=$(mktemp -d) || exit 1
trap 'rm -rf "$IPKG_INSTROOT"' EXIT
mkdir -p "$IPKG_INSTROOT/usr/share/libubox" || exit 1
: > "$IPKG_INSTROOT/usr/share/libubox/jshn.sh"
ln -s "$base/files/lib" "$IPKG_INSTROOT/lib" || exit 1
. "$base/files/lib/mwan3/mwan3.sh"

MWAN3_STATUS_DIR="$IPKG_INSTROOT"
MWAN3_STATUS_IPTABLES_LOG_DIR="$IPKG_INSTROOT"
config_get() { MMX_MASK=0x3f00; }
config_get_bool() { source_routing=1; }
config_load() { :; }
uci_toggle_state() { :; }
LOG() { :; }
mwan3_init || exit 1

IP=mock_ip
mock_ip() {
	case "$*" in
	'route list table all') printf '%s\n' "$fixture";;
	*) printf '%s\n' "$*";;
	esac
}

check() {
	local result expected="$1"
	shift
	result=$(mwan3_route_change "$@") || exit 1
	[ "$result" = "$expected" ] || {
		printf 'expected [%s], got [%s]\n' "$expected" "$result" >&2
		exit 1
	}
}

fixture='1 default via 192.0.2.1 dev wan table 1 proto 201 metric 10
1 default via 192.0.2.2 dev wan2 table 1 proto 201 metric 20
1 default via 192.0.2.3 dev wan3 table 2 proto 99 metric 10'
check '' replace 1 'default via 192.0.2.1 dev wan metric 10'
check 'route del table 1 default via 192.0.2.1 dev wan metric 10 proto 201
route add table 1 default via 192.0.2.4 dev wan metric 10 proto 201' \
	replace 1 'default via 192.0.2.4 dev wan metric 10'
if mwan3_route_change add 2 'default dev wan'; then exit 1; fi

fixture='6 2001:db8::/32 from 2001:db8:1::/48 table 1 proto 201 metric 50
6 2001:db8::/32 from 2001:db8:2::/48 table 1 proto 201 metric 50'
check 'route del table 1 blackhole 2001:db8::/32 from 2001:db8:1::/48 metric 50 proto 201
route add table 1 2001:db8::/32 from 2001:db8:1::/48 dev wan metric 50 proto 201' \
	replace 1 '2001:db8::/32 from 2001:db8:1::/48 dev wan metric 50'
check 'route add table 1 198.51.100.0/24 dev offload0 proto 201' \
	add 1 '198.51.100.0/24 dev offload0 offload'
check 'route del table 1 198.51.100.0/24 dev offload proto 201' \
	del 1 '198.51.100.0/24 dev offload linkdown'
echo 'mwan3 route comparison passed'
