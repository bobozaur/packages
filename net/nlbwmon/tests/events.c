// SPDX-License-Identifier: ISC
/* Exercise dump and multicast interleaving without opening a socket. */
#include <assert.h>
#include "nfnetlink.c"

struct options opt = { .archive_interval = { .type = MONTHLY } };
static bool mapped, pending;
static int probes;

int update_macaddr(int family, const void *addr)
{
	probes++;
	return 0;
}

int lookup_macaddr(int family, const void *addr, struct ether_addr *mac)
{
	return pending ? -ENOENT : 0;
}

struct protocol *lookup_protocol(uint8_t proto, uint16_t port)
{
	static struct protocol service;

	assert(proto == 6 && port == 443);
	return mapped ? &service : NULL;
}

int match_subnet(int family, struct in6_addr *addr)
{
	return addr->s6_addr32[0] == 0xc0000201 ? 0 : -ENOENT;
}

static void add_tuple(struct nl_msg *msg, int type, int port)
{
	bool orig = type == CTA_TUPLE_ORIG;
	struct nlattr *tuple = nla_nest_start(msg, type);
	struct nlattr *ip = nla_nest_start(msg, CTA_TUPLE_IP);
	struct nlattr *proto;

	assert(!nla_put_u32(msg, CTA_IP_V4_SRC, htobe32(orig ? 0xc0000201 : 0xc6336402)));
	assert(!nla_put_u32(msg, CTA_IP_V4_DST, htobe32(orig ? 0xc6336402 : 0xc0000201)));
	nla_nest_end(msg, ip);

	proto = nla_nest_start(msg, CTA_TUPLE_PROTO);
	assert(!nla_put_u8(msg, CTA_PROTO_NUM, 6));
	assert(!nla_put_u16(msg, CTA_PROTO_SRC_PORT, htobe16(orig ? port : 443)));
	assert(!nla_put_u16(msg, CTA_PROTO_DST_PORT, htobe16(orig ? 443 : port)));
	nla_nest_end(msg, proto);
	nla_nest_end(msg, tuple);
}

enum event { NEW, DUMP, DESTROY };

static void emit(struct avl_tree *carry, enum event event, int id, int port, int bytes)
{
	int type = event == DESTROY ? IPCTNL_MSG_CT_DELETE : IPCTNL_MSG_CT_NEW;
	int flags = event == NEW ? NLM_F_CREATE | NLM_F_EXCL : event == DUMP ? NLM_F_MULTI : 0;
	struct nfgenmsg hdr = { .nfgen_family = AF_INET };
	struct nl_msg *msg = nlmsg_alloc_simple((NFNL_SUBSYS_CTNETLINK << 8) | type, flags);

	assert(msg && !nlmsg_append(msg, &hdr, sizeof(hdr), NLMSG_ALIGNTO));
	assert(!nla_put_u32(msg, CTA_ID, htobe32(id)));
	add_tuple(msg, CTA_TUPLE_ORIG, port);
	add_tuple(msg, CTA_TUPLE_REPLY, port);
	if (bytes) {
		struct nlattr *ct = nla_nest_start(msg, CTA_COUNTERS_ORIG);

		assert(!nla_put_u64(msg, CTA_COUNTERS_PACKETS, htobe64(1)));
		assert(!nla_put_u64(msg, CTA_COUNTERS_BYTES, htobe64(bytes)));
		nla_nest_end(msg, ct);
	}
	assert(handle_dump(msg, carry) == NL_SKIP);
	nlmsg_free(msg);
}

static void check(int index, int streams, int bytes)
{
	struct record *r = &gdbh->db->records[index];

	assert(db_entries(gdbh->db) == index + 1);
	assert(be64toh(r->count) == streams);
	assert(be64toh(r->out_bytes) == bytes);
}

int main(void)
{
	struct avl_tree carry;

	gdbh = database_init(&opt.archive_interval, false, 100);
	assert(gdbh);
	emit(NULL, DUMP, 1, 2000, 0);
	assert(!probes && !db_entries(gdbh->db));
	emit(NULL, NEW, 1, 2000, 0);
	check(0, 1, 0);
	mapped = true;
	emit(NULL, DUMP, 1, 2000, 600);
	emit(NULL, DESTROY, 1, 2000, 42);
	check(1, 0, 642);

	/* Both orders, a colliding ID and a reused original tuple. */
	avl_init(&carry, stream_cmp, false, NULL);
	emit(&carry, NEW, 2, 2001, 0);
	emit(&carry, DUMP, 2, 2001, 110);
	emit(&carry, DUMP, 2, 2002, 120);
	emit(&carry, NEW, 2, 2002, 0);
	emit(&carry, DUMP, 3, 2002, 130);
	check(1, 3, 1002);
	free_streams(&carry);
	assert(!carry.count);

	/* Even a failed commit must retain deferred traffic in memory. */
	pending = true;
	emit(NULL, NEW, 4, 2003, 73);
	assert(n_pending_inserts == 1);
	opt.db.directory = "/dev/null/absent";
	assert(database_commit(gdbh) < 0);
	assert(!n_pending_inserts);
	check(1, 4, 1075);
	database_free(gdbh);
	puts("conntrack interleaving, remap, rollover and pending inserts: ok");
	return 0;
}
