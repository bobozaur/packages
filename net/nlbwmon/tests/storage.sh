#!/bin/sh
# SPDX-License-Identifier: ISC
# Run against the prepared nlbwmon source with host libubox, libuci and zlib.
set -eu

src=${1:?usage: storage.sh path/to/patched/nlbwmon}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/calendar.c" "$src/timing.c" -Wl,--wrap=time -o "$work/calendar"
"$work/calendar"

${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/storage.c" "$src/database.c" -lubox -lz -o "$work/check"
${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -ffunction-sections -fdata-sections -I"$src" \
	"$(dirname "$0")/retention.c" "$src/database.c" "$src/timing.c" -lubox -luci -lz \
	-Wl,--gc-sections,--wrap=time,--wrap=stat -o "$work/retention"

for compression in plain gzip; do
	mkdir "$work/$compression"
	(cd "$work/$compression" && ../check "$compression")
	for generations in 2 0; do
		mkdir "$work/$compression-$generations"
		(cd "$work/$compression-$generations" && ../retention "$compression" "$generations")
	done
done
