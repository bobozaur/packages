// SPDX-License-Identifier: ISC
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "protocol.h"

int main(int argc, char **argv)
{
	struct protocol *pr;

	assert(argc == 2);
	assert(!setenv("NLBWMON_CONFIG", "config", 1));
	assert(!init_protocols(!strcmp(argv[1], "explicit") ? "external" : NULL));
	pr = lookup_protocol(6, 54321);
	if (!strcmp(argv[1], "mapped")) {
		assert(pr && !strcmp(pr->name, "Example service"));
		assert(lookup_protocol(17, 53) && !lookup_protocol(6, 80));
	} else if (!strcmp(argv[1], "empty")) {
		assert(!pr && !lookup_protocol(6, 80));
	} else {
		assert(!pr && lookup_protocol(6, 80));
	}
	printf("protocol mappings (%s): ok\n", argv[1]);
}
