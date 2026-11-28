#ifndef ETN_M2_PRESENTATION_H
#define ETN_M2_PRESENTATION_H
#include "m0_core.h"
#define M2_FRAME_MAGIC 0x3246504d
#define M2_FRAME_VERSION 1
#define M2_HEADER_WORDS 40
#define M2_FRAME_MAX (64 * 1024 * 1024)
/* Explicit LE 64-bit words, never compiler structure layout. See info().
 * NULL/0 queries size; insufficient capacity returns -1 without writing.
 * Reading does not advance simulation/observation identity or events. */
M0_API const char *m2_presentation_info(void);
M0_API int m2_presentation_frame(uint8_t *out, int capacity);
M0_API const char *m2_presentation_error(void);
#endif
