#!/bin/sh
# Run with BusyBox ash, netifd's utils.sh and libubox jshn.
# shellcheck disable=SC1090,SC1091,SC2034
set -e
base="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
INCLUDE_ONLY=1
. "${NETIFD_DIR:-/lib/netifd}/utils.sh"
. "${JSHN_SH:-/usr/share/libubox/jshn.sh}"
. "$base/files/usr/share/openvpn/openvpn.options"
. "$base/files/lib/netifd/proto/openvpn.sh"

build() {
	exec_params=
	ALLOW_DEPRECATED=0
	json_load "$1" || return 1
	option_builder build "$OPENVPN_BOOLS" bool
	option_builder build "$OPENVPN_PARAMS_STRING" string
	option_builder build "$OPENVPN_PARAMS_FILE" file
	option_builder build "$OPENVPN_LIST" list
}

build '{
	"disable_dco": false,
	"data_ciphers": ["AES-256-GCM", "AES-128-GCM", "CHACHA20-POLY1305"],
	"remote": ["xn--bcher-kva.example 1194", "backup.example 443"],
	"route": ["192.0.2.0 255.255.255.0", "198.51.100.0 255.255.255.0"],
	"tls_cipher": ["A", "B"],
	"tls_ciphersuites": ["C", "D"],
	"tls_groups": ["E", "F"]
}' || exit 1
[ "$exec_params" = 'data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305
remote xn--bcher-kva.example 1194
remote backup.example 443
route 192.0.2.0 255.255.255.0
route 198.51.100.0 255.255.255.0
tls-cipher A:B
tls-ciphersuites C:D
tls-groups E:F' ]

build '{"disable_dco":true,"data_ciphers":["AES-256-GCM:AES-128-GCM"],"route":[]}' || exit 1
[ "$exec_params" = 'disable-dco
data-ciphers AES-256-GCM:AES-128-GCM' ]
build '{"ccd_exclusive":true,"client_config_dir":"/tmp","tmp_dir":"/tmp","tls_export_cert":"/tmp","capath":"/tmp","chroot":"/tmp"}' || exit 1
[ "$exec_params" = "ccd-exclusive
capath '/tmp'
chroot '/tmp'
client-config-dir '/tmp'
tls-export-cert '/tmp'
tmp-dir '/tmp'" ]

# LuCI can move a profile while its relative includes remain in place.
build '{"config":"/etc/openvpn/external config/example.ovpn"}' || exit 1
[ "$exec_params" = "config '/etc/openvpn/external config/example.ovpn'" ]
exec_params=
openvpn_workdir
[ "$exec_params" = "cd '/etc/openvpn/external config'" ]
build '{"config":"/etc/openvpn/test/profile-1.cfg","cd":"/etc/openvpn/external config"}' || exit 1
exec_params=
openvpn_workdir
[ "$exec_params" = "cd '/etc/openvpn/external config'" ]
build '{"config":"site.conf","cd":"/etc/openvpn/team","ca":"certs/ca.pem","dh":"none"}' || exit 1
[ "$exec_params" = "ca 'certs/ca.pem'
config 'site.conf'
dh 'none'" ]
exec_params=
openvpn_workdir
[ "$exec_params" = "cd '/etc/openvpn/team'" ]
build '{"config":"team/site.conf"}' || exit 1
exec_params=
openvpn_workdir
[ "$exec_params" = "cd '/'" ]
mode=server
tls_server=1
build '{"client_connect":"on-connect","tls_verify":"on-verify","auth_user_pass_verify":"verify"}' || exit 1
[ -z "$exec_params" ]
script_security=2
build '{"client_connect":"on-connect","tls_verify":"on-verify","auth_user_pass_verify":"verify"}' || exit 1
[ "$exec_params" = "auth-user-pass-verify 'verify' via-file
client-connect 'on-connect'
tls-verify 'on-verify'" ]
build '{}' || exit 1
openvpn_workdir
[ "$exec_params" = "cd '/'" ]
echo 'OpenVPN option generation passed'
