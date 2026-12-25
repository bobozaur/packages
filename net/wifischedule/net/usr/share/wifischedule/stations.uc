'use strict';

import * as nl80211 from 'nl80211';

// An empty dump returns null without an error. Any incomplete lookup
// must leave the graceful stop pending, including a disappearing interface.
function dump(cmd, attrs) {
	let records = nl80211.request(cmd, nl80211.const.NLM_F_DUMP, attrs);
	if (nl80211.error() || type(records ?? []) != 'array')
		exit(1);

	return records ?? [];
}

let ignored = split(uc(ARGV[0] ?? ''), /\s+/);
for (let iface in dump(nl80211.const.NL80211_CMD_GET_INTERFACE)) {
	// Wireless devices without a netdev have no station table.
	if (!iface.ifindex && !iface.ifname)
		continue;
	if (!iface.ifindex || !iface.ifname)
		exit(1);

	let active = [];
	for (let station in dump(nl80211.const.NL80211_CMD_GET_STATION, { ifindex: iface.ifindex })) {
		if (!station.mac)
			exit(1);
		let mac = uc(station.mac);
		if (index(ignored, mac) < 0)
			push(active, mac);
	}

	if (length(active))
		printf('%s: %s\n', iface.ifname, join(' ', active));
}
