#!/bin/sh
# SPDX-License-Identifier: ISC
# Run against the prepared source with host libubox, libuci, libnl and zlib.
set -eu

src=${1:?usage: storage.sh path/to/patched/nlbwmon}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/calendar.c" "$src/timing.c" -Wl,--wrap=time -o "$work/calendar"
"$work/calendar"

nl=${LIBNL_FLAGS:-$(pkg-config --cflags --libs libnl-genl-3.0)}
# The flags contain separate search paths and libraries.
# shellcheck disable=SC2086
${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/events.c" "$src/database.c" "$src/timing.c" \
	$nl -lubox -lz -o "$work/events"
"$work/events"

${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/protocols.c" "$src/protocol.c" -lubox -luci -o "$work/protocols"
(
	cd "$work"
	echo '6 80 HTTP' > external
	printf "config nlbwmon\n option protocol_database 'external'\n" > original
	cp original config
	printf " option protocol_mapping '17 53 DNS\n6 54321 Example service\n'\n" > pending
	./protocols original
	cat pending >> config
	./protocols mapped
	./protocols explicit
	cp original config
	./protocols rollback
	printf " option protocol_mapping '\n'\n" >> config
	./protocols empty
)

${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/storage.c" "$src/database.c" "$src/timing.c" \
	-Wl,--wrap=interval_timestamp -lubox -lz -o "$work/check"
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
