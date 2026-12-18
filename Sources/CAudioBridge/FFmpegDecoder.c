#include "CAudioBridge.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/opt.h>
#include <libavutil/samplefmt.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

struct PDFFmpegDecoder {
    AVFormatContext *fmt_ctx;
    AVCodecContext *codec_ctx;
    AVIOContext *custom_avio;
    AVPacket *pkt;
    AVFrame *frame;
    int audio_stream_idx;

    PDStreamInfo info;
    int bytes_per_sample;

    // Residual decoded PCM buffer when a single AVFrame exceeds caller's max_frames
    uint8_t *pending_buf;
    int pending_frames;
    int pending_offset_frames;
    int pending_capacity_frames;

    // Frame tracking and CUE window
    int64_t current_abs_frame;
    int64_t window_start_frame;
    int64_t window_end_frame; // <= 0 means unlimited
    int64_t discard_frames;   // Frames to drop after seek to achieve exact frame positioning
    bool eof_reached;
    bool flushed_decoder;
};

static void set_error(char *buf, size_t len, const char *msg, int averr) {
    if (!buf || len == 0) return;
    if (averr < 0) {
        char avbuf[128] = {0};
        av_strerror(averr, avbuf, sizeof(avbuf));
        snprintf(buf, len, "%s: %s", msg, avbuf);
    } else {
        snprintf(buf, len, "%s", msg);
    }
}

static PDSampleFormat select_output_format(enum AVSampleFormat fmt, int *out_bits, int *out_bytes_per_sample, int codec_bits) {
    switch (fmt) {
        case AV_SAMPLE_FMT_U8:
        case AV_SAMPLE_FMT_U8P:
        case AV_SAMPLE_FMT_S16:
        case AV_SAMPLE_FMT_S16P:
            *out_bits = 16;
            *out_bytes_per_sample = 2;
            return PD_SAMPLE_S16;
        case AV_SAMPLE_FMT_S32:
        case AV_SAMPLE_FMT_S32P:
            *out_bits = (codec_bits > 0 && codec_bits <= 32) ? codec_bits : 24;
            *out_bytes_per_sample = 4;
            return PD_SAMPLE_S32;
        case AV_SAMPLE_FMT_FLT:
        case AV_SAMPLE_FMT_FLTP:
        case AV_SAMPLE_FMT_DBL:
        case AV_SAMPLE_FMT_DBLP:
        default:
            *out_bits = (codec_bits > 0 && codec_bits <= 32) ? codec_bits : 32;
            *out_bytes_per_sample = 4;
            return PD_SAMPLE_F32;
    }
}

static void populate_stream_info(AVFormatContext *fmt_ctx,
                                 AVStream *st,
                                 AVCodecContext *codec_ctx,
                                 PDStreamInfo *info,
                                 int *out_bytes_per_sample) {
    memset(info, 0, sizeof(PDStreamInfo));
    info->sample_rate = codec_ctx->sample_rate;
    info->channels = codec_ctx->ch_layout.nb_channels;
    if (info->channels <= 0) info->channels = 2;

    int raw_bits = codec_ctx->bits_per_raw_sample;
    if (raw_bits <= 0) raw_bits = st->codecpar->bits_per_coded_sample;
    if (raw_bits <= 0) raw_bits = av_get_bits_per_sample(st->codecpar->codec_id);

    int out_bits = 16;
    int bps = 2;
    info->sample_format = select_output_format(codec_ctx->sample_fmt, &out_bits, &bps, raw_bits);
    info->bits_per_sample = out_bits;
    if (out_bytes_per_sample) *out_bytes_per_sample = bps;

    double dur = 0.0;
    if (st->duration != AV_NOPTS_VALUE && st->time_base.den > 0) {
        dur = (double)st->duration * av_q2d(st->time_base);
    } else if (fmt_ctx->duration != AV_NOPTS_VALUE && fmt_ctx->duration > 0) {
        dur = (double)fmt_ctx->duration / (double)AV_TIME_BASE;
    }
    info->duration_seconds = dur > 0.0 ? dur : 0.0;
    info->total_frames = (dur > 0.0 && info->sample_rate > 0)
        ? (int64_t)(dur * (double)info->sample_rate + 0.5)
        : -1;

    info->bitrate = codec_ctx->bit_rate > 0 ? codec_ctx->bit_rate : fmt_ctx->bit_rate;
    const AVCodecDescriptor *desc = avcodec_descriptor_get(st->codecpar->codec_id);
    if (desc && desc->name) {
        snprintf(info->codec_name, sizeof(info->codec_name), "%s", desc->name);
    } else if (codec_ctx->codec && codec_ctx->codec->name) {
        snprintf(info->codec_name, sizeof(info->codec_name), "%s", codec_ctx->codec->name);
    }

    info->has_attached_picture = false;
    for (unsigned i = 0; i < fmt_ctx->nb_streams; i++) {
        if (fmt_ctx->streams[i]->disposition & AV_DISPOSITION_ATTACHED_PIC) {
            info->has_attached_picture = true;
            break;
        }
    }
}

static PDFFmpegDecoder *init_decoder_from_fmt_ctx(AVFormatContext *fmt_ctx,
                                                  AVIOContext *custom_avio,
                                                  PDStreamInfo *out_info,
                                                  char *err_buf,
                                                  size_t err_buf_len) {
    av_log_set_level(AV_LOG_QUIET);
    int ret = avformat_find_stream_info(fmt_ctx, NULL);
    if (ret < 0) {
        set_error(err_buf, err_buf_len, "avformat_find_stream_info failed", ret);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    int stream_idx = av_find_best_stream(fmt_ctx, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (stream_idx < 0) {
        set_error(err_buf, err_buf_len, "No audio stream found", stream_idx);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    AVStream *st = fmt_ctx->streams[stream_idx];
    const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
    if (!codec) {
        set_error(err_buf, err_buf_len, "Unsupported audio codec", 0);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    AVCodecContext *codec_ctx = avcodec_alloc_context3(codec);
    if (!codec_ctx) {
        set_error(err_buf, err_buf_len, "Failed to allocate codec context", 0);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    ret = avcodec_parameters_to_context(codec_ctx, st->codecpar);
    if (ret < 0) {
        set_error(err_buf, err_buf_len, "avcodec_parameters_to_context failed", ret);
        avcodec_free_context(&codec_ctx);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    codec_ctx->thread_count = 1; // Keep memory footprint minimal & deterministic
    ret = avcodec_open2(codec_ctx, codec, NULL);
    if (ret < 0) {
        set_error(err_buf, err_buf_len, "avcodec_open2 failed", ret);
        avcodec_free_context(&codec_ctx);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    PDFFmpegDecoder *dec = (PDFFmpegDecoder *)calloc(1, sizeof(PDFFmpegDecoder));
    if (!dec) {
        avcodec_free_context(&codec_ctx);
        avformat_close_input(&fmt_ctx);
        if (custom_avio) {
            av_freep(&custom_avio->buffer);
            avio_context_free(&custom_avio);
        }
        return NULL;
    }

    dec->fmt_ctx = fmt_ctx;
    dec->codec_ctx = codec_ctx;
    dec->custom_avio = custom_avio;
    dec->audio_stream_idx = stream_idx;
    dec->pkt = av_packet_alloc();
    dec->frame = av_frame_alloc();

    populate_stream_info(fmt_ctx, st, codec_ctx, &dec->info, &dec->bytes_per_sample);
    *out_info = dec->info;
    return dec;
}

PDFFmpegDecoder *pd_decoder_open_file(const char *path,
                                      PDStreamInfo *out_info,
                                      char *err_buf,
                                      size_t err_buf_len) {
    av_log_set_level(AV_LOG_QUIET);
    AVFormatContext *fmt_ctx = NULL;
    int ret = avformat_open_input(&fmt_ctx, path, NULL, NULL);
    if (ret < 0) {
        set_error(err_buf, err_buf_len, "avformat_open_input failed", ret);
        return NULL;
    }
    return init_decoder_from_fmt_ctx(fmt_ctx, NULL, out_info, err_buf, err_buf_len);
}

PDFFmpegDecoder *pd_decoder_open_custom(void *opaque,
                                        PDAVIOReadCallback read_cb,
                                        PDAVIOSeekCallback seek_cb,
                                        const char *filename_hint,
                                        PDStreamInfo *out_info,
                                        char *err_buf,
                                        size_t err_buf_len) {
    av_log_set_level(AV_LOG_QUIET);
    const int avio_buf_size = 65536;
    uint8_t *avio_buf = (uint8_t *)av_malloc(avio_buf_size);
    if (!avio_buf) {
        set_error(err_buf, err_buf_len, "Failed to allocate AVIO buffer", 0);
        return NULL;
    }

    AVIOContext *avio = avio_alloc_context(avio_buf, avio_buf_size, 0, opaque, read_cb, NULL, seek_cb);
    if (!avio) {
        av_free(avio_buf);
        set_error(err_buf, err_buf_len, "avio_alloc_context failed", 0);
        return NULL;
    }
    avio->seekable = (seek_cb != NULL) ? AVIO_SEEKABLE_NORMAL : 0;

    AVFormatContext *fmt_ctx = avformat_alloc_context();
    if (!fmt_ctx) {
        av_freep(&avio->buffer);
        avio_context_free(&avio);
        set_error(err_buf, err_buf_len, "avformat_alloc_context failed", 0);
        return NULL;
    }
    fmt_ctx->pb = avio;
    fmt_ctx->flags |= AVFMT_FLAG_CUSTOM_IO;

    int ret = avformat_open_input(&fmt_ctx, filename_hint ? filename_hint : "", NULL, NULL);
    if (ret < 0) {
        set_error(err_buf, err_buf_len, "avformat_open_input (custom AVIO) failed", ret);
        // avformat_open_input frees fmt_ctx on failure, NOT our custom avio
        av_freep(&avio->buffer);
        avio_context_free(&avio);
        return NULL;
    }
    return init_decoder_from_fmt_ctx(fmt_ctx, avio, out_info, err_buf, err_buf_len);
}

void pd_decoder_set_frame_window(PDFFmpegDecoder *dec, int64_t start_frame, int64_t end_frame) {
    dec->window_start_frame = start_frame > 0 ? start_frame : 0;
    dec->window_end_frame = end_frame > 0 ? end_frame : 0;
    if (dec->window_start_frame > 0) {
        pd_decoder_seek_frame(dec, 0);
    }
}

int pd_decoder_seek_frame(PDFFmpegDecoder *dec, int64_t frame_index) {
    if (frame_index < 0) frame_index = 0;
    int64_t target_abs = dec->window_start_frame + frame_index;
    AVStream *st = dec->fmt_ctx->streams[dec->audio_stream_idx];

    int64_t ts = av_rescale_q(target_abs,
                              (AVRational){1, dec->info.sample_rate},
                              st->time_base);

    // Seek slightly before target to ensure codec priming & exact frame accuracy
    int64_t seek_ts = ts;
    int ret = av_seek_frame(dec->fmt_ctx, dec->audio_stream_idx, seek_ts, AVSEEK_FLAG_BACKWARD);
    if (ret < 0) {
        ret = avformat_seek_file(dec->fmt_ctx, dec->audio_stream_idx, INT64_MIN, seek_ts, seek_ts, 0);
        if (ret < 0) return ret;
    }

    avcodec_flush_buffers(dec->codec_ctx);
    dec->pending_frames = 0;
    dec->pending_offset_frames = 0;
    dec->eof_reached = false;
    dec->flushed_decoder = false;
    dec->current_abs_frame = target_abs;
    dec->discard_frames = 0;

    // Decode first packet PTS if available to compute exact sample discard count
    // Handled dynamically on first decoded frame when frame->pts != AV_NOPTS_VALUE
    dec->discard_frames = -target_abs - 1; // Sentinel encoding target_abs for first frame alignment
    return 0;
}

static void interleave_frame_bitexact(PDFFmpegDecoder *dec, const AVFrame *frame, uint8_t *dst) {
    int ch = dec->info.channels;
    int n = frame->nb_samples;
    enum AVSampleFormat fmt = (enum AVSampleFormat)frame->format;

    switch (dec->info.sample_format) {
        case PD_SAMPLE_S16: {
            int16_t *out = (int16_t *)dst;
            if (fmt == AV_SAMPLE_FMT_S16) {
                memcpy(out, frame->data[0], (size_t)n * (size_t)ch * sizeof(int16_t));
            } else if (fmt == AV_SAMPLE_FMT_S16P) {
                for (int i = 0; i < n; i++) {
                    for (int c = 0; c < ch; c++) {
                        const int16_t *plane = (const int16_t *)frame->data[c];
                        out[i * ch + c] = plane[i];
                    }
                }
            } else if (fmt == AV_SAMPLE_FMT_U8) {
                const uint8_t *src = frame->data[0];
                for (int i = 0; i < n * ch; i++) {
                    out[i] = (int16_t)(((int)src[i] - 128) << 8);
                }
            } else if (fmt == AV_SAMPLE_FMT_U8P) {
                for (int i = 0; i < n; i++) {
                    for (int c = 0; c < ch; c++) {
                        out[i * ch + c] = (int16_t)(((int)frame->data[c][i] - 128) << 8);
                    }
                }
            }
            break;
        }
        case PD_SAMPLE_S32: {
            int32_t *out = (int32_t *)dst;
            if (fmt == AV_SAMPLE_FMT_S32) {
                memcpy(out, frame->data[0], (size_t)n * (size_t)ch * sizeof(int32_t));
            } else if (fmt == AV_SAMPLE_FMT_S32P) {
                for (int i = 0; i < n; i++) {
                    for (int c = 0; c < ch; c++) {
                        const int32_t *plane = (const int32_t *)frame->data[c];
                        out[i * ch + c] = plane[i];
                    }
                }
            }
            break;
        }
        case PD_SAMPLE_F32: {
            float *out = (float *)dst;
            if (fmt == AV_SAMPLE_FMT_FLT) {
                memcpy(out, frame->data[0], (size_t)n * (size_t)ch * sizeof(float));
            } else if (fmt == AV_SAMPLE_FMT_FLTP) {
                for (int i = 0; i < n; i++) {
                    for (int c = 0; c < ch; c++) {
                        const float *plane = (const float *)frame->data[c];
                        out[i * ch + c] = plane[i];
                    }
                }
            } else if (fmt == AV_SAMPLE_FMT_DBL) {
                const double *src = (const double *)frame->data[0];
                for (int i = 0; i < n * ch; i++) out[i] = (float)src[i];
            } else if (fmt == AV_SAMPLE_FMT_DBLP) {
                for (int i = 0; i < n; i++) {
                    for (int c = 0; c < ch; c++) {
                        const double *plane = (const double *)frame->data[c];
                        out[i * ch + c] = (float)plane[i];
                    }
                }
            }
            break;
        }
    }
}

int pd_decoder_read_frames(PDFFmpegDecoder *dec, uint8_t *out_buf, int max_frames) {
    if (max_frames <= 0) return 0;
    int frame_stride = dec->info.channels * dec->bytes_per_sample;
    int written = 0;

    while (written < max_frames) {
        // Check CUE window end
        if (dec->window_end_frame > 0 && dec->current_abs_frame >= dec->window_end_frame) {
            dec->eof_reached = true;
            break;
        }

        // 1. Drain pending frames first
        if (dec->pending_frames > 0) {
            int avail = dec->pending_frames;
            int need = max_frames - written;
            int take = avail < need ? avail : need;
            if (dec->window_end_frame > 0) {
                int64_t rem = dec->window_end_frame - dec->current_abs_frame;
                if (rem <= 0) {
                    dec->eof_reached = true;
                    break;
                }
                if ((int64_t)take > rem) take = (int)rem;
            }
            memcpy(out_buf + (size_t)written * (size_t)frame_stride,
                   dec->pending_buf + (size_t)dec->pending_offset_frames * (size_t)frame_stride,
                   (size_t)take * (size_t)frame_stride);
            dec->pending_offset_frames += take;
            dec->pending_frames -= take;
            dec->current_abs_frame += take;
            written += take;
            continue;
        }

        if (dec->eof_reached) break;

        // 2. Receive decoded frame from codec
        int ret = avcodec_receive_frame(dec->codec_ctx, dec->frame);
        if (ret == 0) {
            int nb = dec->frame->nb_samples;
            if (nb <= 0) {
                av_frame_unref(dec->frame);
                continue;
            }

            // Resolve seek frame-precision alignment on first frame after seek
            int skip = 0;
            if (dec->discard_frames < 0) {
                int64_t target_abs = -(dec->discard_frames + 1);
                dec->discard_frames = 0;
                if (dec->frame->pts != AV_NOPTS_VALUE) {
                    AVStream *st = dec->fmt_ctx->streams[dec->audio_stream_idx];
                    int64_t frame_start = av_rescale_q(dec->frame->pts,
                                                       st->time_base,
                                                       (AVRational){1, dec->info.sample_rate});
                    if (frame_start < target_abs) {
                        dec->discard_frames = target_abs - frame_start;
                    }
                    dec->current_abs_frame = frame_start > target_abs ? frame_start : target_abs;
                }
            }
            if (dec->discard_frames > 0) {
                if (dec->discard_frames >= nb) {
                    dec->discard_frames -= nb;
                    av_frame_unref(dec->frame);
                    continue;
                } else {
                    skip = (int)dec->discard_frames;
                    dec->discard_frames = 0;
                }
            }

            // Ensure pending buffer has enough room
            if (nb > dec->pending_capacity_frames) {
                uint8_t *new_buf = (uint8_t *)realloc(dec->pending_buf, (size_t)nb * (size_t)frame_stride);
                if (!new_buf) {
                    av_frame_unref(dec->frame);
                    return -1;
                }
                dec->pending_buf = new_buf;
                dec->pending_capacity_frames = nb;
            }

            interleave_frame_bitexact(dec, dec->frame, dec->pending_buf);
            dec->pending_offset_frames = skip;
            dec->pending_frames = nb - skip;
            av_frame_unref(dec->frame);
            continue;
        } else if (ret == AVERROR_EOF) {
            dec->eof_reached = true;
            break;
        } else if (ret != AVERROR(EAGAIN)) {
            return ret;
        }

        // 3. Read next packet from demuxer
        if (dec->flushed_decoder) {
            dec->eof_reached = true;
            break;
        }
        ret = av_read_frame(dec->fmt_ctx, dec->pkt);
        if (ret < 0) {
            // EOF: flush decoder
            avcodec_send_packet(dec->codec_ctx, NULL);
            dec->flushed_decoder = true;
            continue;
        }
        if (dec->pkt->stream_index == dec->audio_stream_idx) {
            avcodec_send_packet(dec->codec_ctx, dec->pkt);
        }
        av_packet_unref(dec->pkt);
    }

    return written;
}

int64_t pd_decoder_current_frame(const PDFFmpegDecoder *dec) {
    int64_t rel = dec->current_abs_frame - dec->window_start_frame;
    return rel > 0 ? rel : 0;
}

void pd_decoder_close(PDFFmpegDecoder *dec) {
    if (!dec) return;
    free(dec->pending_buf);
    if (dec->frame) av_frame_free(&dec->frame);
    if (dec->pkt) av_packet_free(&dec->pkt);
    if (dec->codec_ctx) avcodec_free_context(&dec->codec_ctx);
    if (dec->fmt_ctx) avformat_close_input(&dec->fmt_ctx);
    if (dec->custom_avio) {
        av_freep(&dec->custom_avio->buffer);
        avio_context_free(&dec->custom_avio);
    }
    free(dec);
}

int pd_probe_file(const char *path, PDStreamInfo *out_info) {
    PDFFmpegDecoder *dec = pd_decoder_open_file(path, out_info, NULL, 0);
    if (!dec) return -1;
    pd_decoder_close(dec);
    return 0;
}

int pd_probe_custom(void *opaque,
                    PDAVIOReadCallback read_cb,
                    PDAVIOSeekCallback seek_cb,
                    const char *filename_hint,
                    PDStreamInfo *out_info) {
    PDFFmpegDecoder *dec = pd_decoder_open_custom(opaque, read_cb, seek_cb, filename_hint, out_info, NULL, 0);
    if (!dec) return -1;
    pd_decoder_close(dec);
    return 0;
}
