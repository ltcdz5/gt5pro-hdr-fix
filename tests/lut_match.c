#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../src/lut_match.h"

int main(int argc, char **argv)
{
	unsigned char table[GAMUT_SZ];
	int i;

	assert(argc == 4);
	for (i = 1; i < argc; i++) {
		FILE *f = fopen(argv[i], "rb");
		assert(f && fread(table, 1, sizeof(table), f) == sizeof(table));
		assert(fgetc(f) == EOF);
		fclose(f);
		assert(lut_valid(table));
		assert(lut_kind(fnv32(table, sizeof(table))) == (i == 1 ? LUT_LAND : LUT_OTHER));
	}
	assert(lut_kind(0x1333d2b9u) == LUT_PORT);
	assert(lut_kind(0x5f8c2761u) == LUT_PORT);
	assert(lut_kind(0x8777be4fu) == LUT_OTHER);
	/* A valid unknown LUT with B/R below 0.97 must pass through. */
	memset(table, 0, sizeof(table));
	table[8] = 1;
	table[10028] = 5;
	table[10032] = 255;
	assert(lut_valid(table));
	assert(lut_kind(fnv32(table, sizeof(table))) == LUT_OTHER);
	table[8] = 2;
	assert(!lut_valid(table));
	table[8] = 1;
	table[GAMUT_COL_OFFSET + 1] = 0x10;
	assert(!lut_valid(table));
	puts("LUT whitelist and payload validation passed");
	return 0;
}
