#!/bin/sh
# SPDX-License-Identifier: ISC
# Run against the prepared nlbwmon source with host libubox and zlib.
set -eu

src=${1:?usage: storage.sh path/to/patched/nlbwmon}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

${CC:-cc} -D_GNU_SOURCE -std=gnu99 -Wall -I"$src" \
	"$(dirname "$0")/storage.c" "$src/database.c" -lubox -lz -o "$work/check"

for compression in plain gzip; do
	mkdir "$work/$compression"
	(cd "$work/$compression" && ../check "$compression")
done
