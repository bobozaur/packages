// SPDX-License-Identifier: GPL-2.0-only
/*
 * From the prepared usteer source directory, with libubox and libubus headers:
 * cc -I. -Os -ffunction-sections -fdata-sections /path/to/steering.c \
 *    policy.c band_steering.c ubus.c local_node.c sta.c timeout.c measurement.c \
 *    -Wl,--gc-sections -lubox -o steering && ./steering
 */
#include <assert.h>
#include "usteer.h"
#include "node.h"

struct usteer_config config;
struct ubus_context *ubus_ctx;
uint64_t current_time = 100000;

static struct usteer_local_node ap, target;
static struct sta sta;
static struct sta_info si;
static unsigned int calls, neighbors, token, timer;
static bool imminent;
static int result;

void debug_msg(int level, const char *func, int line, const char *format, ...)
{
}

struct usteer_node *usteer_node_get_next_neighbor(struct usteer_node *cur,
						  struct usteer_node *last)
{
	return NULL;
}

/* Capture the hostapd request and simulate its ubus completion. */
int ubus_invoke_fd(struct ubus_context *ctx, uint32_t obj, const char *method,
		   struct blob_attr *msg, ubus_data_handler_t cb, void *priv,
		   int timeout, int fd)
{
	struct blob_attr *attr, *nr;
	int rem, left;

	assert(!strcmp(method, "bss_transition_request"));
	calls++;
	neighbors = token = timer = 0;
	imminent = false;
	blob_for_each_attr(attr, msg, rem) {
		const char *name = blobmsg_name(attr);

		if (!strcmp(name, "neighbors")) {
			blobmsg_for_each_attr(nr, attr, left)
				neighbors++;
		} else if (!strcmp(name, "dialog_token")) {
			token = blobmsg_get_u32(attr);
		} else if (!strcmp(name, "disassociation_imminent")) {
			imminent = blobmsg_get_bool(attr);
		} else if (!strcmp(name, "disassociation_timer")) {
			timer = blobmsg_get_u32(attr);
		}
	}
	return result;
}

static void request(bool band)
{
	if (band) {
		ap.band_steering_interval = 30;
		usteer_band_steering_perform_steer(&ap);
	} else {
		usteer_policy_request_roam(&si, &target.node);
	}
}

static void check(bool band, struct blob_attr *report)
{
	unsigned int level;

	sta.aggressiveness = 4;
	calls = 0;
	target.node.rrm_nr = NULL;
	request(band);
	assert(!calls && !si.kick_time && !si.roam_transition_request_validity_end);

	target.node.rrm_nr = report;
	result = UBUS_STATUS_UNKNOWN_ERROR;
	request(band);
	assert(calls == 1 && neighbors == 1);
	assert(!si.kick_time && !si.roam_transition_request_validity_end);

	result = 0;
	si.bss_transition_dialog_token = UINT8_MAX;
	for (level = 1; level <= 4; level++) {
		sta.aggressiveness = level;
		request(band);
		assert(calls == level + 1 && neighbors == 1 && token == level);
		assert(imminent == (level >= 2));
		/* 10 s at 100 TU per beacon, rounded up. */
		assert(timer == (level >= 3 ? 98 : 0));
		assert(si.kick_time == (level == 4 ? current_time + 10000 : 0));
		assert(!usteer_policy_can_perform_roam(&si));
		current_time += 11000;
	}

	config.aggressiveness = 3;
	usteer_sta_update_config();
	assert(!si.kick_time);
	si.roam_transition_request_validity_end = 0;
}

int main(void)
{
	struct blob_buf report = {};
	void *arr;

	config.roam_kick_delay = 10000;
	config.local_sta_update = 1000;
	config.band_steering_interval = 30000;
	ap.node.freq = 2412;
	ap.beacon_interval = 100;
	target.node.freq = 5180;
	target.node.avl.key = "target";
	avl_insert(&local_nodes, &target.node.avl);
	sta.avl.key = sta.addr;
	avl_insert(&stations, &sta.avl);
	INIT_LIST_HEAD(&ap.node.sta_info);
	INIT_LIST_HEAD(&sta.nodes);
	si.node = &ap.node;
	si.sta = &sta;
	si.connected = STA_CONNECTED;
	si.bss_transition = true;
	si.signal = -45;
	list_add(&si.node_list, &ap.node.sta_info);
	list_add(&si.list, &sta.nodes);

	blob_buf_init(&report, 0);
	arr = blobmsg_open_array(&report, "value");
	blobmsg_add_string(&report, "", "02:00:00:00:00:02");
	blobmsg_add_string(&report, "", "test");
	blobmsg_add_string(&report, "", "02000000000200000000732400");
	blobmsg_close_array(&report, arr);
	check(true, blob_data(report.head));
	check(false, blob_data(report.head));

	target.node.rrm_nr = NULL;
	usteer_ubus_reply_bss_tm_query(&si, 79);
	assert(token == 79 && !neighbors && !imminent && !timer);
	blob_buf_free(&report);
	return 0;
}
