#include <stdlib.h>
#include "ElanZstd.h"
#include "zstd.h"

int elan_zstd_decompress(const void *src, size_t srcSize, void **dst, size_t *dstSize) {
    *dst = NULL;
    *dstSize = 0;
    ZSTD_DStream *ds = ZSTD_createDStream();
    if (!ds) return -1;
    ZSTD_initDStream(ds);
    size_t cap = srcSize * 4 + ZSTD_DStreamOutSize();
    unsigned char *out = (unsigned char *)malloc(cap);
    if (!out) { ZSTD_freeDStream(ds); return -1; }
    size_t pos = 0;
    ZSTD_inBuffer in = { src, srcSize, 0 };
    for (;;) {
        if (cap - pos < ZSTD_DStreamOutSize()) {
            size_t ncap = cap * 2;
            unsigned char *n = (unsigned char *)realloc(out, ncap);
            if (!n) { free(out); ZSTD_freeDStream(ds); return -1; }
            out = n;
            cap = ncap;
        }
        ZSTD_outBuffer o = { out + pos, cap - pos, 0 };
        size_t r = ZSTD_decompressStream(ds, &o, &in);
        if (ZSTD_isError(r)) { free(out); ZSTD_freeDStream(ds); return -2; }
        pos += o.pos;
        if (in.pos == in.size && (r == 0 || o.pos == 0)) break;
    }
    ZSTD_freeDStream(ds);
    *dst = out;
    *dstSize = pos;
    return 0;
}

void elan_zstd_free(void *p) { free(p); }
