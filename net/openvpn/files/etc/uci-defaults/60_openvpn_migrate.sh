#!/bin/sh

[ -f /etc/config/openvpn ] || exit 0

# Read both packages once. UCI owns quoting, list order and atomic publication;
# a failed migration leaves this defaults script in place for the next boot.
ucode - <<'EOF'
'use strict';
import { cursor } from 'uci';

function enabled(value) {
	return type(value) == 'string' && match(value, /^(1|on|true|yes|enabled)$/);
}

const uci = cursor();
const legacy = uci.get_all('openvpn');
const network = uci.get_all('network');
if (!legacy || !network)
	die('Unable to load OpenVPN or network settings\n');

let changed = false;
for (let name, section in legacy) {
	// Only named instances have a stable netifd interface identity.
	if (section['.type'] != 'openvpn' || section['.anonymous'] || name in network)
		continue;

	const auto = enabled(section.enable) || enabled(section.enabled);
	if (!uci.set('network', name, 'interface') ||
	    !uci.set('network', name, 'proto', 'openvpn') ||
	    !uci.set('network', name, 'auto', auto ? '1' : '0'))
		die(`Unable to create OpenVPN interface ${name}\n`);

	for (let key, value in section) {
		if (substr(key, 0, 1) == '.' || key == 'enable' || key == 'enabled' || key == 'auto')
			continue;
		// Netifd splits a scalar assigned to an array at whitespace. Keep
		// the arguments of one legacy directive together as one list item.
		if (type(value) == 'string' && key in ['remote', 'route', 'push', 'setenv', 'setenv_safe'])
			value = [value];
		if (!uci.set('network', name, key == 'proto' ? 'ovpnproto' : key, value))
			die(`Unable to migrate OpenVPN option ${name}.${key}\n`);
	}
	changed = true;
}

if (changed && !uci.commit('network'))
	die('Unable to commit migrated OpenVPN interfaces\n');
EOF
