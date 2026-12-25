#!/bin/sh
# OpenVPN netifd proto handler for OpenWrt
# Copyright (C) 2026
# shellcheck disable=SC1091,SC3043,SC3060

[ -n "$INCLUDE_ONLY" ] || {
	[ -x /usr/sbin/openvpn ] || exit 0
	. /lib/functions.sh
	. /usr/share/openvpn/openvpn.options # OPENVPN_* options
	. ../netifd-proto.sh
	. /usr/share/libubox/jshn.sh
	init_proto "$@"
}

# Build the config one directive at a time. Values can contain "--" and
# backslashes, so a command line cannot be split back into a config file.
openvpn_option() {
	exec_params="${exec_params:+$exec_params$N}$1"
}

openvpn_write() {
	local path="$1" tmp
	shift
	tmp=$(mktemp "$path.XXXXXX") || return 1
	printf '%s\n' "$@" > "$tmp" && mv -f "$tmp" "$path" && return 0
	rm -f "$tmp"
	return 1
}

option_builder() {
	# option_builder <action:add|build> <option names> <type>
	local action="$1" fields="$2" opt_type="$3"
	local f v type keys key val joined

	for f in $fields
	do
		if [ "$action" = "add" ]; then
			f=${f%%:*}
			case "$opt_type" in
				bool) proto_config_add_boolean "$f:bool" ;;
				protobool) proto_config_add_boolean "$f:protobool" ;;
				uinteger) proto_config_add_int "$f:uinteger" ;;
				integer) proto_config_add_int "$f:integer" ;;
				string) proto_config_add_string "$f:string" ;;
				protostring) proto_config_add_string "$f:protostring" ;;
				file) proto_config_add_string "$f:file" ;;
				list) proto_config_add_array "$f:list" ;;
			esac
		elif [ "$action" = "build" ]; then
			[ "${f#*:}" = "d" ] && [ "$ALLOW_DEPRECATED" = 0 ] && continue
			f=${f%%:*}
			case "$opt_type" in
				bool)
					json_get_var v "$f"
					[ "$v" = 1 ] && openvpn_option "${f//_/-}"
					;;
				uinteger|integer|string)
					json_get_var v "$f"
					case $f in
						push_remove)
							[ -n "$v" ] && openvpn_option "${f//_/-} '$v'"
						;;
						*)
							[ -n "$v" ] && openvpn_option "${f//_/-} $v"
						;;
					esac
					;;
				file)
					case "$f" in
						# Resolve inline values below before writing these.
						askpass|auth_user_pass) continue ;;
						# These hooks are always wrapped at level 3.
						up|down|route_up|route_pre_down|tls_crypt_v2_verify)
							[ "${script_security:-3}" != 3 ] || continue
							;;
						http_proxy_user_pass)
							json_get_var v "$f"
							[ -z "$v" ] || openvpn_option "http-proxy-user-pass '$v'"
							continue
							;;
					esac
					json_get_var v "$f"
					[ -n "$v" ] || continue
					case "$f" in
						# OpenVPN resolves directories relative to --cd and
						# reports invalid paths. Never silently omit them.
						capath|chroot|client_config_dir|tls_export_cert|tmp_dir)
							openvpn_option "${f//_/-} '$v'" ;;
						auth_user_pass_verify)
							[ -f "$v" ] && openvpn_option "auth-user-pass-verify '$v' via-file" ;;
						*)
							[ -f "$v" ] && openvpn_option "${f//_/-} '$v'" ;;
					esac
					;;
				list)
					json_get_type type "$f"
					case "$type" in
					object|array)
						joined=
						json_select "$f"
						json_get_keys keys
						for key in $keys; do
							json_get_var val "$key"
							case $f in
								data_ciphers|tls_cipher|tls_ciphersuites|tls_groups)
									# Repeating these directives replaces the previous list.
									[ -z "$val" ] || append joined "$val" ':'
								;;
								push)
									openvpn_option "push '$val'"
								;;
								*)
									openvpn_option "${f//_/-} $val"
								;;
							esac
						done
						json_select ..
						[ -z "$joined" ] || openvpn_option "${f//_/-} $joined"
						;;
					*)  ;;
					esac
					;;
			esac
		fi
	done
	return 0
}


# Not real config params used by openvpn - only by our proto handler
PROTO_BOOLS='
allow_deprecated
ipv6
'

PROTO_STRINGS='
cd
username
password
cert_password
ovpnproto
'

proto_openvpn_init_config() {
	available=1
	no_device=1
	lasterror=1
	renew_handler=1

	# There may be OpenVPN options which mean that a tap L2 device exists.
	# TODO: Set no_device to depend on tap device

	proto_config_add_defaults

	# Add proto config options - netifd compares these for changes between interface events
	option_builder add "$PROTO_BOOLS" protobool
	option_builder add "$PROTO_STRINGS" string
	option_builder add "$OPENVPN_BOOLS" bool
	option_builder add "$OPENVPN_UINTS" uinteger
	option_builder add "$OPENVPN_INTS" integer
	option_builder add "$OPENVPN_PARAMS_STRING" string
	option_builder add "$OPENVPN_PARAMS_FILE" file
	option_builder add "$OPENVPN_LIST" list
}

openvpn_workdir() {
	local config_file cd_dir

	json_get_var cd_dir cd ''
	if [ -z "$cd_dir" ]; then
		json_get_var config_file config ''
		cd_dir="${config_file%/*}"
		[ -n "$cd_dir" ] && [ "$cd_dir" != "$config_file" ] || cd_dir="/"
	fi
	openvpn_option "cd '$cd_dir'"
}

proto_openvpn_setup() {
	local config="$1"
	local conf_file="/var/run/openvpn.$config.conf"
	local exec_params cp_file auth_file script_security tmp_dir

	exec_params=

	json_get_var dev_type dev_type
	[ -z "$dev_type" ] && openvpn_option "dev-type tun"
	json_get_var ovpnproto ovpnproto
	[ -n "$ovpnproto" ] && openvpn_option "proto $ovpnproto"

	openvpn_workdir
	openvpn_option "status /var/run/openvpn.$config.status"
	openvpn_option "syslog openvpn_$config"
	json_get_var tmp_dir tmp_dir
	[ -n "$tmp_dir" ] || openvpn_option "tmp-dir /tmp"

	json_get_var ALLOW_DEPRECATED allow_deprecated
	[ -z "$ALLOW_DEPRECATED" ] && ALLOW_DEPRECATED=0

	json_get_var script_security script_security

	option_builder build "$OPENVPN_BOOLS" bool
	option_builder build "$OPENVPN_UINTS" uinteger
	option_builder build "$OPENVPN_INTS" integer
	option_builder build "$OPENVPN_PARAMS_STRING" string
	option_builder build "$OPENVPN_PARAMS_FILE" file
	option_builder build "$OPENVPN_LIST" list

	json_get_vars auth_user_pass askpass username password cert_password

	mkdir -p /var/run || return 1
	# combine into --askpass:
	if [ -n "$cert_password" ]; then
		cp_file="/var/run/openvpn.$config.pass"
		openvpn_write "$cp_file" "$cert_password" || return 1
		openvpn_option "askpass $cp_file"
	elif [ -n "$askpass" ]; then
		openvpn_option "askpass '$askpass'"
	fi

	# combine into --auth-user-pass:
	if [ -n "$username" ] || [ -n "$password" ]; then
		auth_file="/var/run/openvpn.$config.auth"
		openvpn_write "$auth_file" "${username:-}" "${password:-}" || return 1
		openvpn_option "auth-user-pass $auth_file"
	elif [ -n "$auth_user_pass" ]; then
		openvpn_option "auth-user-pass '$auth_user_pass'"
	fi

	# Add default hotplug handling if 'script_security' option is equal '3'
	if [ "${script_security:-3}" -eq 3 ]; then
		local ipv6
		local up down route_up route_pre_down
		local client tls_client tls_server
		local tls_crypt_v2_verify mode learn_address client_connect
		local client_crresponse client_disconnect auth_user_pass_verify

		logger -t "openvpn(proto)" \
			-p daemon.info "Enabled default hotplug processing, as the openvpn configuration 'script_security' is '3'"

		openvpn_option "setenv INTERFACE $config"
		# An explicit value was emitted by OPENVPN_UINTS above.
		[ -n "$script_security" ] || openvpn_option "script-security 3"

		json_get_vars up down route_up route_pre_down
		json_get_vars tls_crypt_v2_verify mode learn_address client_connect
		json_get_vars client_crresponse client_disconnect auth_user_pass_verify

		json_get_vars ipv6
		#default ipv6 is enabled
		[ -n "$ipv6" ] || ipv6=1
		openvpn_option "setenv IPV6 '$ipv6'"

		json_get_vars ifconfig_noexec route_noexec
		[ -z "$ifconfig_noexec" ] && openvpn_option "ifconfig-noexec"
		[ -z "$route_noexec" ] && openvpn_option "route-noexec"

		openvpn_option "up '/usr/libexec/openvpn-hotplug'"
		[ -n "$up" ] && openvpn_option "setenv user_up '$up'"

		openvpn_option "down '/usr/libexec/openvpn-hotplug'"
		[ -n "$down" ] && openvpn_option "setenv user_down '$down'"

		openvpn_option "route-up '/usr/libexec/openvpn-hotplug'"
		[ -n "$route_up" ] && openvpn_option "setenv user_route_up '$route_up'"

		openvpn_option "route-pre-down '/usr/libexec/openvpn-hotplug'"
		[ -n "$route_pre_down" ] && openvpn_option "setenv user_route_pre_down '$route_pre_down'"

		openvpn_option "tls-crypt-v2-verify '/usr/libexec/openvpn-hotplug'"
		[ -n "$tls_crypt_v2_verify" ] && openvpn_option "setenv user_tls_crypt_v2_verify '$tls_crypt_v2_verify'"

		[ "$mode" = 'server' ] && {
			openvpn_option "learn-address '/usr/libexec/openvpn-hotplug'"
			[ -n "$learn_address" ] && openvpn_option "setenv user_learn_address '$learn_address'"
			openvpn_option "client-connect '/usr/libexec/openvpn-hotplug'"
			[ -n "$client_connect" ] && openvpn_option "setenv user_client_connect '$client_connect'"
			openvpn_option "client-crresponse '/usr/libexec/openvpn-hotplug'"
			[ -n "$client_crresponse" ] && openvpn_option "setenv user_client_crresponse '$client_crresponse'"
			openvpn_option "client-disconnect '/usr/libexec/openvpn-hotplug'"
			[ -n "$client_disconnect" ] && openvpn_option "setenv user_client_disconnect '$client_disconnect'"

			[ -n "$auth_user_pass_verify" ] && {
				openvpn_option "auth-user-pass-verify '/usr/libexec/openvpn-hotplug' via-file"
				openvpn_option "setenv user_auth_user_pass_verify '$auth_user_pass_verify'"
			}
		}

		json_get_vars client tls_client tls_server
		if [ "$client" = 1 ] || [ "$tls_client" = 1 ]; then
			openvpn_option "ipchange '/usr/libexec/openvpn-hotplug'"
			json_get_var ipchange ipchange
			[ -n "$ipchange" ] && openvpn_option "setenv user_ipchange '$ipchange'"
		fi

		if [ "$tls_client" = 1 ] || [ "$tls_server" = 1 ]; then
			openvpn_option "tls-verify '/usr/libexec/openvpn-hotplug'"
			json_get_var tls_verify tls_verify
			[ -n "$tls_verify" ] && openvpn_option "setenv user_tls_verify '$tls_verify'"
		fi
	else
		logger -t "openvpn(proto)" \
			-p daemon.warn "Default hotplug processing disabled, as the openvpn configuration 'script_security' is less than '3'"
	fi

	openvpn_write "$conf_file" "$exec_params" || return 1
	proto_run_command "$config" openvpn --config "$conf_file"

	# last param wins; user provided status or syslog supersedes.
}

proto_openvpn_renew() {
	config="$1"
	local sigusr1

	sigusr1="$(kill -l SIGUSR1)"
	[ -n "$sigusr1" ] && proto_kill_command "$config" "$sigusr1"
}

proto_openvpn_teardown() {
	local iface="$1"
	rm -f \
		"/var/run/openvpn.$iface.conf" \
		"/var/run/openvpn.$iface.pass" \
		"/var/run/openvpn.$iface.auth" \
		"/var/run/openvpn.$iface.status" 
	proto_kill_command "$iface"
}

[ -n "$INCLUDE_ONLY" ] || {
	add_protocol openvpn
}
