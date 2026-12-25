'use strict';

const codes = { NL80211_CMD_GET_INTERFACE: 1, NL80211_CMD_GET_STATION: 2, NLM_F_DUMP: 4 };
export { codes as 'const' };

let failure;
export function error() {
	let message = failure;
	failure = null;
	return message;
}

export function request(cmd, flags, attrs) {
	assert(flags == codes.NLM_F_DUMP);
	if (cmd == codes.NL80211_CMD_GET_INTERFACE) {
		if (scenario == 'enumeration') {
			failure = 'Enumeration failed';
			return null;
		}
		return [ { ifname: 'radio0', ifindex: 4 }, { ifname: 'radio1', ifindex: 7 } ];
	}

	assert(cmd == codes.NL80211_CMD_GET_STATION);
	assert(attrs.ifindex == 4 || attrs.ifindex == 7);
	if (attrs.ifindex == 4)
		return null;
	if (scenario == 'stations') {
		failure = 'Station dump failed';
		return null;
	}
	if (scenario == 'interrupted')
		return false;
	if (scenario == 'clients')
		return [ { mac: 'aa:00:00:00:00:01' }, { mac: 'aa:00:00:00:00:02' } ];
	return [];
}
