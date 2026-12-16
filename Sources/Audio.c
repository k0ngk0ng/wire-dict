#include "Bridge.h"
#include <ogg/ogg.h>
#include <speex/speex.h>
#include <speex/speex_header.h>
#include <stdio.h>
#include <string.h>
#include <vorbis/vorbisfile.h>

static int16_t *gd_decode_vorbis(const uint8_t *bytes, size_t length, int *rate, size_t *frames) {
    FILE *input = fmemopen((void *)bytes, length, "rb");
    if (!input)
        return NULL;
    OggVorbis_File file;
    if (ov_open(input, &file, NULL, 0)) {
        fclose(input);
        return NULL;
    }
    vorbis_info *info = ov_info(&file, -1);
    ogg_int64_t size = ov_pcm_total(&file, -1);
    int16_t *pcm = NULL;
    if (info && size > 0 && size < 16000000 && info->channels > 0) {
        *rate = (int)info->rate;
        pcm = calloc(size, sizeof(int16_t));
        int section = 0;
        int16_t buffer[4096];
        while (pcm && *frames < size) {
            long count = ov_read(&file, (char *)buffer, sizeof(buffer), 0, 2, 1, &section);
            if (count <= 0)
                break;
            for (long i = 0; i < count / 2 && *frames < size; i += info->channels) {
                pcm[(*frames)++] = buffer[i];
            }
        }
    }
    ov_clear(&file);
    return pcm;
}

int16_t *gd_decode_ogg(const uint8_t *bytes, size_t length, int *rate, size_t *frames) {
    *frames = 0;
    if (length < 40 || length > 32000000 || memcmp(bytes, "OggS", 4))
        return NULL;
    if (!memmem(bytes, length < 200 ? length : 200, "Speex   ", 8)) {
        return gd_decode_vorbis(bytes, length, rate, frames);
    }
    ogg_sync_state sync;
    ogg_stream_state stream;
    ogg_page page;
    ogg_packet packet;
    SpeexBits bits;
    speex_bits_init(&bits);
    ogg_sync_init(&sync);
    char *data = ogg_sync_buffer(&sync, length);
    void *decoder = NULL;
    int16_t *pcm = NULL;
    int ready = 0, step = 0, packet_index = 0, skip = 2, repeat = 1;
    size_t capacity = 0;
    if (!data)
        goto finish;
    memcpy(data, bytes, length);
    ogg_sync_wrote(&sync, length);
    while (ogg_sync_pageout(&sync, &page) == 1) {
        if (!ready) {
            if (ogg_stream_init(&stream, ogg_page_serialno(&page)))
                goto finish;
            ready = 1;
        }
        if (ogg_stream_pagein(&stream, &page))
            break;
        while (ogg_stream_packetout(&stream, &packet) == 1) {
            packet_index++;
            if (packet_index == 1) {
                SpeexHeader *header = speex_packet_to_header((char *)packet.packet, (int)packet.bytes);
                if (!header)
                    goto finish;
                if (header->mode >= 0 && header->mode < 3 && header->extra_headers >= 0 &&
                    header->extra_headers < 20) {
                    decoder = speex_decoder_init(speex_lib_get_mode(header->mode));
                    *rate = header->rate;
                    skip += header->extra_headers;
                    if (header->frames_per_packet > 0 && header->frames_per_packet <= 64)
                        repeat = header->frames_per_packet;
                }
                speex_header_free(header);
                if (!decoder)
                    goto finish;
                speex_decoder_ctl(decoder, SPEEX_GET_FRAME_SIZE, &step);
                if (step <= 0 || step > 4096)
                    goto finish;
            }
            if (packet_index <= skip)
                continue;
            speex_bits_read_from(&bits, (char *)packet.packet, (int)packet.bytes);
            for (int i = 0; i < repeat; i++) {
                if (*frames + step > capacity) {
                    if (capacity > 8000000)
                        goto finish;
                    capacity = capacity * 2 + 4096;
                    int16_t *more = realloc(pcm, capacity * sizeof(int16_t));
                    if (!more)
                        goto finish;
                    pcm = more;
                }
                if (speex_decode_int(decoder, &bits, pcm + *frames) != 0)
                    break;
                *frames += step;
            }
        }
    }
finish:
    if (decoder)
        speex_decoder_destroy(decoder);
    speex_bits_destroy(&bits);
    if (ready)
        ogg_stream_clear(&stream);
    ogg_sync_clear(&sync);
    return pcm;
}
