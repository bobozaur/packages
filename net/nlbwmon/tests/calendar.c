// SPDX-License-Identifier: ISC
#include <assert.h>
#include <endian.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#include "timing.h"

static time_t instant;

time_t __wrap_time(time_t *out)
{
	if (out)
		*out = instant;
	return instant;
}

static void check(const char *spec, int today, int current, int previous)
{
	struct interval intv;
	struct tm date = {
		.tm_year = today / 10000 - 1900,
		.tm_mon = (today / 100) % 100 - 1,
		.tm_mday = today % 100,
		.tm_hour = 12,
		.tm_isdst = -1,
	};

	instant = mktime(&date);
	assert(!interval_pton(spec, &intv));
	assert(interval_timestamp(&intv, 0) == current);
	assert(interval_timestamp(&intv, -1) == previous);
}

int main(void)
{
	struct interval intv;

	setenv("TZ", "UTC0", 1);
	/* Keep the existing on-disk convention: zero is the last day. */
	check("-1", 20260328, 20260227, 20260130);
	check("-1", 20260330, 20260330, 20260227);
	check("0", 20240329, 20240229, 20240131);
	check("0", 20240331, 20240331, 20240229);
	check("-4", 20260101, 20251227, 20251126);
	check("31", 20260228, 20260228, 20260131);
	check("31", 20260301, 20260228, 20260131);
	check("1", 20260101, 20260101, 20251201);
	check("2026-03-03/7", 20260305, 20260303, 20260224);
	check("2026-03-03/7", 20260302, 20260224, 20260217);
	assert(!interval_pton("1", &intv));
	assert(!interval_timestamp(&intv, -2147483647));
	assert(!interval_pton("2026-03-01/365", &intv));
	assert(!interval_timestamp(&intv, -2147483647));
	assert(interval_pton("2026-03-01/365d", &intv));
	assert(interval_pton("32", &intv));
	assert(interval_pton("-31", &intv));
	puts("accounting dates, leap years, offsets and retention bounds: ok");
	return 0;
}
