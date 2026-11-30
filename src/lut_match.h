/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef HDRFIX_LUT_MATCH_H
#define HDRFIX_LUT_MATCH_H

#ifdef __KERNEL__
#include <linux/string.h>
#else
#include <string.h>
#endif

#define GAMUT_SZ 39536
#define GAMUT_COL_OFFSET 204
#define GAMUT_COL_END 39532
#define GAMUT_WHITE_INDEX (17 * 17 * 17 - 1)
#define GAMUT_WHITE_OFFSET (GAMUT_COL_OFFSET + (GAMUT_WHITE_INDEX / 4 + GAMUT_WHITE_INDEX % 4 * 1229) * 8)

enum lut_kind { LUT_OTHER, LUT_LAND, LUT_PORT, LUT_PORT_FALLBACK };

struct lut_fingerprint_cache {
	unsigned char *bytes;
	unsigned int fingerprint;
	int valid;
};

static inline unsigned int fnv32(const unsigned char *p, unsigned int len)
{
	unsigned int hash = 2166136261u;

	while (len--)
		hash = (hash ^ *p++) * 16777619u;
	return hash;
}

static inline int lut_cached_fingerprint(const struct lut_fingerprint_cache *cache,
					const unsigned char *payload, unsigned int *fingerprint)
{
	if (!cache->valid || memcmp(cache->bytes, payload, GAMUT_SZ))
		return 0;
	*fingerprint = cache->fingerprint;
	return 1;
}

static inline void lut_cache_store(struct lut_fingerprint_cache *cache,
				   const unsigned char *payload, unsigned int fingerprint)
{
	memcpy(cache->bytes, payload, GAMUT_SZ);
	cache->fingerprint = fingerprint;
	cache->valid = 1;
}

static inline enum lut_kind lut_kind(unsigned int fp, const unsigned char *payload, int land_ready)
{
	const unsigned char *white = payload + GAMUT_WHITE_OFFSET;
	unsigned int blue, red;

	switch (fp) {
	case 0x8777be4fu: return LUT_OTHER;
	case 0xb9b4c7e9u:
		if (land_ready)
			return LUT_LAND;
		break;
	case 0x1333d2b9u:
	case 0x5f8c2761u: return LUT_PORT;
	}

	blue = white[0] | ((unsigned int)(white[1] & 0x0f) << 8);
	red = white[4] | ((unsigned int)white[5] << 8) |
	      ((unsigned int)white[6] << 16) | ((unsigned int)white[7] << 24);
	return red && blue * 100ULL < red * 97ULL ? LUT_PORT_FALLBACK : LUT_OTHER;
}

static inline int lut_mode17(const unsigned char *p)
{
	return p[8] == 1 && !p[9] && !p[10] && !p[11];
}

static inline int lut_valid(const unsigned char *p)
{
	unsigned int i;

	if (!lut_mode17(p) || (p[0] & ~1u))
		return 0;
	for (i = 1; i < 8; i++)
		if (p[i])
			return 0;
	for (i = GAMUT_COL_OFFSET; i < GAMUT_COL_END; i += 8)
		if ((p[i+1] | p[i+3] | p[i+5]) & 0xf0 || p[i+6] || p[i+7])
			return 0;
	return 1;
}
#endif
