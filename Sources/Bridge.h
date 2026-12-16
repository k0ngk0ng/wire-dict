#include <lzo/lzo1x.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdlib.h>
#include <zlib.h>

int16_t *gd_decode_ogg(const uint8_t *bytes, size_t length, int *rate, size_t *frames);
