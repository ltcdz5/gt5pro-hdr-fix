/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef HDRFIX_LUT_MATCH_H
#define HDRFIX_LUT_MATCH_H

#define GAMUT_SZ 39536
#define GAMUT_COL_OFFSET 204
#define GAMUT_COL_END 39532

enum lut_kind { LUT_OTHER, LUT_LAND, LUT_PORT };

static inline unsigned int fnv32(const unsigned char *p, unsigned int len)
{
	unsigned int hash = 2166136261u;

	while (len--)
		hash = (hash ^ *p++) * 16777619u;
	return hash;
}

static inline enum lut_kind lut_kind(unsigned int fp)
{
	switch (fp) {
	case 0xb9b4c7e9u: return LUT_LAND;
	case 0x1333d2b9u:
	case 0x5f8c2761u: return LUT_PORT;
	default: return LUT_OTHER;
	}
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
