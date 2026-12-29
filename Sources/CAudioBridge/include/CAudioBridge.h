#ifndef CAUDIO_BRIDGE_H
#define CAUDIO_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// ============================================================================
// 1. Lock-Free SPSC Ring Buffer (Real-Time Audio Thread Safe: 0 locks, 0 allocs)
// ============================================================================

typedef struct PDRingBuffer PDRingBuffer;

PDRingBuffer * _Nullable pd_ring_create(size_t min_capacity_bytes);
void pd_ring_destroy(PDRingBuffer * _Nullable rb);
void pd_ring_reset(PDRingBuffer * _Nonnull rb);
void pd_ring_flush_lockfree(PDRingBuffer * _Nonnull rb);
size_t pd_ring_capacity(const PDRingBuffer * _Nonnull rb);
size_t pd_ring_available_read(const PDRingBuffer * _Nonnull rb);
size_t pd_ring_available_write(const PDRingBuffer * _Nonnull rb);
size_t pd_ring_write(PDRingBuffer * _Nonnull rb, const uint8_t * _Nonnull data, size_t len);
size_t pd_ring_read(PDRingBuffer * _Nonnull rb, uint8_t * _Nonnull out_data, size_t len);
size_t pd_ring_write_aligned(PDRingBuffer * _Nonnull rb, const uint8_t * _Nonnull data, size_t len, size_t frame_stride);
size_t pd_ring_read_aligned(PDRingBuffer * _Nonnull rb, uint8_t * _Nonnull out_data, size_t max_len, size_t frame_stride);
void pd_ring_record_io_callback(PDRingBuffer * _Nonnull rb);
uint64_t pd_ring_io_callback_count(const PDRingBuffer * _Nonnull rb);
void pd_ring_reset_io_callback_count(PDRingBuffer * _Nonnull rb);
void pd_ring_record_io_underrun(PDRingBuffer * _Nonnull rb);
uint64_t pd_ring_io_underrun_count(const PDRingBuffer * _Nonnull rb);
void pd_ring_reset_io_underrun_count(PDRingBuffer * _Nonnull rb);
void pd_ring_arm_underrun_tracking(PDRingBuffer * _Nonnull rb);
void pd_ring_disarm_underrun_tracking(PDRingBuffer * _Nonnull rb);
bool pd_ring_is_underrun_tracking_armed(const PDRingBuffer * _Nonnull rb);
void pd_ring_set_intentional_drain(PDRingBuffer * _Nonnull rb, bool draining);
bool pd_ring_is_intentional_drain(const PDRingBuffer * _Nonnull rb);

// Lock-free real-time output fade-out ramp state (for zero-latency manual track skip fade-out)
void pd_ring_arm_rt_fadeout(PDRingBuffer * _Nonnull rb, uint32_t total_frames);
void pd_ring_clear_rt_fadeout(PDRingBuffer * _Nonnull rb);
void pd_ring_get_rt_fadeout(const PDRingBuffer * _Nonnull rb, uint32_t * _Nonnull out_elapsed, uint32_t * _Nonnull out_total);
void pd_ring_advance_rt_fadeout(PDRingBuffer * _Nonnull rb, uint32_t frames);
bool pd_ring_is_rt_fadeout_active(const PDRingBuffer * _Nonnull rb);
bool pd_ring_is_rt_fadeout_complete(const PDRingBuffer * _Nonnull rb);

// ============================================================================
// 2. FFmpeg Decoder (Local File + Custom Remote AVIOContext Bridge)
// ============================================================================

typedef enum {
    PD_SAMPLE_S16 = 1,   // Interleaved signed 16-bit integer
    PD_SAMPLE_S32 = 2,   // Interleaved signed 32-bit integer (24-bit left-aligned in top 24 bits)
    PD_SAMPLE_F32 = 3    // Interleaved 32-bit IEEE float
} PDSampleFormat;

typedef struct {
    int32_t sample_rate;
    int32_t channels;
    int32_t bits_per_sample;     // Source bit depth: 16, 24, 32
    PDSampleFormat sample_format;
    int64_t total_frames;        // Estimated total PCM frames (-1 if unknown)
    double duration_seconds;
    int64_t bitrate;
    char codec_name[64];
    bool has_attached_picture;
} PDStreamInfo;

// Custom AVIO callbacks for streaming remote sources (NAS / Cloud / S3 / HTTP Range)
typedef int (*PDAVIOReadCallback)(void * _Nullable opaque, uint8_t * _Nonnull buf, int buf_size);
typedef int64_t (*PDAVIOSeekCallback)(void * _Nullable opaque, int64_t offset, int whence);

// Standard whence constants matching FFmpeg AVSEEK_SIZE
#define PD_SEEK_SET  0
#define PD_SEEK_CUR  1
#define PD_SEEK_END  2
#define PD_SEEK_SIZE 0x10000

typedef struct PDFFmpegDecoder PDFFmpegDecoder;

PDFFmpegDecoder * _Nullable pd_decoder_open_file(const char * _Nonnull path,
                                                 PDStreamInfo * _Nonnull out_info,
                                                 char * _Nullable err_buf,
                                                 size_t err_buf_len);

PDFFmpegDecoder * _Nullable pd_decoder_open_custom(void * _Nullable opaque,
                                                   PDAVIOReadCallback _Nonnull read_cb,
                                                   PDAVIOSeekCallback _Nullable seek_cb,
                                                   const char * _Nullable filename_hint,
                                                   PDStreamInfo * _Nonnull out_info,
                                                   char * _Nullable err_buf,
                                                   size_t err_buf_len);

// Set optional CUE virtual track frame window [start_frame, end_frame). end_frame <= 0 means until EOF.
void pd_decoder_set_frame_window(PDFFmpegDecoder * _Nonnull dec, int64_t start_frame, int64_t end_frame);

// Seek to frame offset relative to start of track (or CUE window start). Returns 0 on success.
int pd_decoder_seek_frame(PDFFmpegDecoder * _Nonnull dec, int64_t frame_index);

// Decode next chunk of interleaved PCM frames into out_buf (capacity in frames).
// Returns frames decoded (>0), 0 on EOF, <0 on error.
int pd_decoder_read_frames(PDFFmpegDecoder * _Nonnull dec,
                           uint8_t * _Nonnull out_buf,
                           int max_frames);

int64_t pd_decoder_current_frame(const PDFFmpegDecoder * _Nonnull dec);
void pd_decoder_close(PDFFmpegDecoder * _Nullable dec);

// Fast metadata/audio spec probe (reads headers only!)
int pd_probe_file(const char * _Nonnull path, PDStreamInfo * _Nonnull out_info);
int pd_probe_custom(void * _Nullable opaque,
                    PDAVIOReadCallback _Nonnull read_cb,
                    PDAVIOSeekCallback _Nullable seek_cb,
                    const char * _Nullable filename_hint,
                    PDStreamInfo * _Nonnull out_info);

// ============================================================================
// 3. libsoxr Ultra-High-Quality Resampler (VHQ Linear / Minimum Phase)
// ============================================================================

typedef enum {
    PD_SOXR_QUALITY_HQ    = 0,  // SOXR_HQ (20-bit)
    PD_SOXR_QUALITY_VHQ   = 1,  // SOXR_VHQ (28-bit, default)
    PD_SOXR_QUALITY_32BIT = 2   // SOXR_32_BITQ (32-bit)
} PDSoxrQuality;

typedef struct PDSoxrResampler PDSoxrResampler;

PDSoxrResampler * _Nullable pd_soxr_create(double in_rate,
                                           double out_rate,
                                           int channels,
                                           bool minimum_phase);

PDSoxrResampler * _Nullable pd_soxr_create_ex(double in_rate,
                                              double out_rate,
                                              int channels,
                                              PDSoxrQuality quality,
                                              bool minimum_phase,
                                              bool use_float64);

// Process interleaved float32 frames (pass in_buf == NULL & in_frames == 0 to flush tail).
// Returns output frames produced (>=0) or <0 on error.
int pd_soxr_process_f32(PDSoxrResampler * _Nonnull r,
                        const float * _Nullable in_buf,
                        size_t in_frames,
                        float * _Nonnull out_buf,
                        size_t out_capacity_frames,
                        size_t * _Nullable out_in_consumed);

// Process interleaved float64 frames (pass in_buf == NULL & in_frames == 0 to flush tail).
// Returns output frames produced (>=0) or <0 on error.
int pd_soxr_process_f64(PDSoxrResampler * _Nonnull r,
                        const double * _Nullable in_buf,
                        size_t in_frames,
                        double * _Nonnull out_buf,
                        size_t out_capacity_frames,
                        size_t * _Nullable out_in_consumed);

void pd_soxr_reset(PDSoxrResampler * _Nonnull r);
void pd_soxr_destroy(PDSoxrResampler * _Nullable r);

// ============================================================================
// 4. libssh SFTP Bridge (NAS SFTP Directory Browse + Random-Access Streaming)
// ============================================================================

typedef struct PDSFTPSession PDSFTPSession;
typedef struct PDSFTPFile PDSFTPFile;

typedef struct {
    char name[512];
    uint64_t size;
    bool is_directory;
    uint64_t mtime;
} PDSFTPEntry;

PDSFTPSession * _Nullable pd_sftp_connect(const char * _Nonnull host,
                                          int port,
                                          const char * _Nonnull username,
                                          const char * _Nullable password,
                                          const char * _Nullable private_key_path,
                                          char * _Nullable err_buf,
                                          size_t err_buf_len);

void pd_sftp_disconnect(PDSFTPSession * _Nullable session);

// Returns count of entries written (>=0), or <0 on error.
int pd_sftp_list_dir(PDSFTPSession * _Nonnull session,
                     const char * _Nonnull remote_path,
                     PDSFTPEntry * _Nonnull out_entries,
                     int max_entries);

int pd_sftp_stat(PDSFTPSession * _Nonnull session,
                 const char * _Nonnull remote_path,
                 uint64_t * _Nonnull out_size,
                 bool * _Nonnull out_is_dir);

PDSFTPFile * _Nullable pd_sftp_open_file(PDSFTPSession * _Nonnull session,
                                         const char * _Nonnull remote_path);

int64_t pd_sftp_read_at(PDSFTPFile * _Nonnull file,
                        uint64_t offset,
                        uint8_t * _Nonnull out_buf,
                        size_t len);

void pd_sftp_close_file(PDSFTPFile * _Nullable file);

#ifdef __cplusplus
}
#endif

#endif // CAUDIO_BRIDGE_H
