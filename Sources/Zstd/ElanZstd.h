#ifndef ELAN_ZSTD_H
#define ELAN_ZSTD_H
#include <stddef.h>

/// Decompresses a complete zstd stream (one or more frames).
/// On success returns 0 and sets *dst (free it with elan_zstd_free) and *dstSize.
int elan_zstd_decompress(const void *src, size_t srcSize, void **dst, size_t *dstSize);
void elan_zstd_free(void *p);

#endif
