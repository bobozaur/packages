// SPDX-License-Identifier: ISC
#include <assert.h>
#include <endian.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

#include "database.h"
#include "nfnetlink.h"

struct options opt = {
	.archive_interval = { .type = MONTHLY },
	.db.directory = "media",
	.tempdir = "tmp",
};

static int period = 20260101;

int __wrap_interval_timestamp(const struct interval *intv, int offset)
{
	assert(!offset);
	return period;
}

void nfnetlink_flush_pending(void) {}

int nfnetlink_dump(bool insert)
{
	assert(insert);
	return 0;
}

static struct dbhandle *new_db(void)
{
	struct dbhandle *h = database_init(&opt.archive_interval, false, 1);

	assert(h);
	return h;
}

static void add(struct dbhandle *h, int count)
{
	struct record rec = { .family = AF_INET, .count = htobe64(count) };

	assert(database_insert(h, &rec) == 0);
}

static void check(struct dbhandle *h, int count)
{
	assert(db_entries(h->db) == 1);
	assert(be64toh(h->db->records[0].count) == count);
}

static void check_capacity(void)
{
	struct record a = { .family = AF_INET, .proto = 1, .count = htobe64(3) };
	struct record b = { .family = AF_INET, .proto = 2, .count = htobe64(7) };
	struct record c = { .family = AF_INET, .proto = 3, .count = htobe64(5) };
	struct dbhandle *h;

	period = 20260301;
	h = database_init(&opt.archive_interval, false, 2);
	assert(h && !database_insert(h, &a) && !database_insert(h, &b));
	assert(!database_save(h, "media", period, opt.db.compress));
	database_free(h);

	h = database_init(&opt.archive_interval, true, 2);
	b.count = htobe64(4);
	assert(h && !database_insert(h, &b) && !database_insert(h, &c));
	assert(!database_commit(h));
	database_free(h);

	h = database_init(&opt.archive_interval, false, 2);
	assert(h && !database_load(h, "media", period));
	assert(db_entries(h->db) == 2);
	assert(h->db->records[0].proto == 2 && be64toh(h->db->records[0].count) == 11);
	assert(h->db->records[1].proto == 3 && be64toh(h->db->records[1].count) == 5);
	assert(!database_insert(h, &a) && !database_commit(h));
	database_free(h);

	/* The next eviction must still remove C after a restart. */
	h = database_init(&opt.archive_interval, false, 2);
	assert(h && !database_load(h, "media", period));
	assert(!database_insert(h, &b));
	assert(!database_update(h, &a) && database_update(h, &c) == -ENOENT);
	database_free(h);
}

static void check_limit_change(void)
{
	struct record rec = { .family = AF_INET, .count = htobe64(7) };
	struct dbhandle *h;

	period = 20260401;
	h = database_init(&opt.archive_interval, false, 3);
	assert(h);
	for (rec.proto = 1; rec.proto <= 3; rec.proto++)
		assert(!database_insert(h, &rec));
	assert(!database_commit(h));
	assert(!database_save(h, "tmp", 0, opt.db.compress));
	database_free(h);

	/* A trial configuration must never become a writer of a partial
	 * table, whether loaded on startup, at recovery, or on a late mount. */
	h = database_init(&opt.archive_interval, false, 2);
	assert(h && database_load(h, "media", period) == -EFBIG);
	assert(database_load(h, "tmp", 0) == -EFBIG);
	assert(!db_entries(h->db));
	rec.proto = 3;
	rec.count = htobe64(4);
	assert(!database_insert(h, &rec));
	assert(database_commit(h) == -EFBIG);
	check(h, 4);
	database_free(h);

	h = database_init(&opt.archive_interval, false, 3);
	assert(h && !database_load(h, "media", period));
	assert(db_entries(h->db) == 3);
	assert(h->db->records[2].proto == 3 && be64toh(h->db->records[2].count) == 7);
	database_free(h);
}

int main(int argc, char **argv)
{
	struct dbhandle *h;

	assert(argc == 2);
	opt.db.compress = !strcmp(argv[1], "gzip");
	assert(mkdir("media", 0700) == 0);
	assert(mkdir("drive", 0700) == 0);
	assert(mkdir("tmp", 0700) == 0);

	/* A drive contains the active period and a restored future period. */
	h = new_db();
	add(h, 7);
	assert(database_save(h, "drive", period, opt.db.compress) == 0);
	add(h, 2);
	assert(database_save(h, "drive", 20260201, !opt.db.compress) == 0);
	database_free(h);

	/* A commit succeeds on the underlying directory before the mount. */
	h = new_db();
	assert(database_load(h, "media", period) == -ENOENT);
	add(h, 4);
	assert(database_commit(h) == 0);
	assert(database_save(h, "tmp", 0, opt.db.compress) == 0);
	database_free(h);

	assert(rename("media", "underlying") == 0);
	assert(rename("drive", "media") == 0);
	h = new_db();
	assert(database_load(h, "tmp", 0) == 0);
	assert(database_commit(h) == 0);
	assert(database_commit(h) == 0);
	check(h, 11);
	assert(database_load(NULL, "tmp", 0) == -ENOENT);

	/* A disconnect must not add the first four a second time. */
	assert(rename("media", "drive") == 0);
	assert(rename("underlying", "media") == 0);
	assert(database_commit(h) == -EXDEV);
	add(h, 1);
	assert(rename("media", "underlying") == 0);
	assert(rename("drive", "media") == 0);
	period = 20260201;
	assert(database_archive(h) == -ESTALE);
	check(h, 9);
	database_free(h);

	h = new_db();
	assert(database_load(h, "media", 20260101) == 0);
	check(h, 12);
	database_free(h);
	check_capacity();
	check_limit_change();
	printf("late mount, recovery, rollover, capacity and limit changes (%s): ok\n", argv[1]);
	return 0;
}
