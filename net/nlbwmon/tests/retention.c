// SPDX-License-Identifier: ISC
/* Exercise the daemon's real refresh callback with a controlled calendar. */
#include <assert.h>
#define main daemon_main
#include "nlbwmon.c"
#undef main

static time_t instant;
static bool pending;

time_t __wrap_time(time_t *out)
{
	if (out)
		*out = instant;
	return instant;
}

int __real_stat(const char *path, struct stat *st);
int __wrap_stat(const char *path, struct stat *st)
{
	if (!strcmp(path, "/var/run/rpcd/snapshot-files/nlbwmon"))
		path = pending ? "config" : "absent";
	return __real_stat(path, st);
}

int nfnetlink_dump(bool insert)
{
	return 0;
}

void nfnetlink_flush_pending(void) {}

static void configure(int generations)
{
	FILE *fp = fopen("config", "w");

	assert(fp);
	fprintf(fp, "config nlbwmon\n"
	            " option database_directory 'media'\n"
	            " option database_interval '2026-03-01/1'\n"
	            " option database_generations '%d'\n", generations);
	assert(!fclose(fp));
}

static void refresh(int day)
{
	struct record rec = { .family = AF_INET, .count = htobe64(7) };

	instant += 86400;
	handle_refresh(&refresh_tm);
	assert(db_timestamp(gdbh->db) == day);
	assert(!database_insert(gdbh, &rec));
	assert(!database_commit(gdbh));
}

static void exists(int period, bool present)
{
	assert(database_validate("media", period, 0) == (present ? 0 : -ENOENT));
}

static void check_legacy_month(void)
{
	struct tm date = { .tm_year = 126, .tm_mon = 2, .tm_mday = 15 };
	struct record rec = { .family = AF_INET, .count = htobe64(7) };

	instant = mktime(&date);
	assert(!interval_pton("31", &opt.archive_interval));
	gdbh = database_init(&opt.archive_interval, false, 3);
	assert(gdbh && db_timestamp(gdbh->db) == 20260228);
	assert(!database_insert(gdbh, &rec));
	/* Older versions used the configured day, even for February. */
	assert(!database_save(gdbh, "media", 20260231, opt.db.compress));
	database_free(gdbh);
	gdbh = database_init(&opt.archive_interval, false, 3);
	assert(gdbh && !database_load(gdbh, "media", 20260228));
	assert(db_timestamp(gdbh->db) == 20260228 && db_entries(gdbh->db) == 1);
	assert(!database_insert(gdbh, &rec) && !database_commit(gdbh));
	database_free(gdbh);
	gdbh = database_init(&opt.archive_interval, false, 3);
	assert(gdbh && !database_load(gdbh, "media", 20260228));
	assert(be64toh(gdbh->db->records[0].count) == 14);
	exists(20260231, true);
	date.tm_mday = 31;
	instant = mktime(&date);
	opt.db.generations = 1;
	assert(database_archive(gdbh) == -ESTALE);
	assert(!database_cleanup(gdbh));
	exists(20260231, false);
	database_free(gdbh);
}

int main(int argc, char **argv)
{
	struct tm date = { .tm_year = 126, .tm_mon = 2, .tm_mday = 1 };
	struct record rec = { .family = AF_INET, .count = htobe64(1) };

	assert(argc == 3);
	setenv("TZ", "UTC0", 1);
	instant = mktime(&date);
	opt.db.compress = !strcmp(argv[1], "gzip");
	opt.db.generations = atoi(argv[2]);
	opt.db.directory = "media";
	opt.tempdir = "tmp";
	assert(!mkdir("media", 0700) && !mkdir("tmp", 0700));
	check_legacy_month();
	/* A short February used to put the active file at the purge cutoff. */
	date.tm_mday = 28;
	instant = mktime(&date);
	assert(!interval_pton("-1", &opt.archive_interval));
	opt.db.generations = 1;
	gdbh = database_init(&opt.archive_interval, false, 3);
	assert(gdbh && db_timestamp(gdbh->db) == 20260227);
	assert(!database_insert(gdbh, &rec) && !database_commit(gdbh));
	assert(database_retention_cutoff() == 20260130 && !database_cleanup(gdbh));
	database_free(gdbh);
	gdbh = database_init(&opt.archive_interval, false, 3);
	assert(gdbh && !database_load(gdbh, "media", 20260227));
	assert(db_entries(gdbh->db) == 1 && be64toh(gdbh->db->records[0].count) == 1);
	database_free(gdbh);

	date.tm_mday = 1;
	instant = mktime(&date);
	opt.db.generations = atoi(argv[2]);
	assert(!interval_pton("2026-03-01/1", &opt.archive_interval));
	setenv("NLBWMON_CONFIG", "config", 1);
	configure(opt.db.generations);
	assert(!uloop_init());
	gdbh = database_init(&opt.archive_interval, false, 3);
	assert(gdbh && !database_insert(gdbh, &rec));
	assert(!database_commit(gdbh));
	refresh(20260302);
	pending = true;
	refresh(20260303);
	exists(20260301, true);
	pending = false;
	configure(10); /* A rollback completed before procd stopped this daemon. */
	handle_refresh(&refresh_tm);
	exists(20260301, true);
	configure(opt.db.generations);
	handle_refresh(&refresh_tm);
	exists(20260301, !opt.db.generations);
	exists(20260302, true);
	refresh(20260304);
	exists(20260302, !opt.db.generations);
	exists(20260303, true);
	exists(20260304, true);
	database_free(gdbh);
	uloop_done();
	printf("confirmed retention, rollback and four periods (%s, -G%s): ok\n",
	       argv[1], argv[2]);
	return 0;
}
