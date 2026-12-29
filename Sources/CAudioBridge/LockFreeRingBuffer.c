#include "CAudioBridge.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct PDRingBuffer {
    uint8_t *buffer;
    size_t capacity; // Always power of two
    size_t mask;
    _Atomic size_t write_pos;
    _Atomic size_t read_pos;
    _Atomic size_t drop_until_pos;
    _Atomic uint64_t io_callback_count;
    _Atomic uint64_t io_underrun_count;
    _Atomic uint32_t io_underrun_armed;
    _Atomic uint32_t io_intentional_drain;
    _Atomic uint32_t rt_fade_total_frames;
    _Atomic uint32_t rt_fade_elapsed_frames;
};

static size_t next_power_of_two(size_t v) {
    if (v < 4096) return 4096;
    v--;
    v |= v >> 1;
    v |= v >> 2;
    v |= v >> 4;
    v |= v >> 8;
    v |= v >> 16;
    v |= v >> 32;
    v++;
    return v;
}

PDRingBuffer *pd_ring_create(size_t min_capacity_bytes) {
    PDRingBuffer *rb = (PDRingBuffer *)calloc(1, sizeof(PDRingBuffer));
    if (!rb) return NULL;
    size_t cap = next_power_of_two(min_capacity_bytes);
    rb->buffer = (uint8_t *)malloc(cap);
    if (!rb->buffer) {
        free(rb);
        return NULL;
    }
    rb->capacity = cap;
    rb->mask = cap - 1;
    atomic_init(&rb->write_pos, 0);
    atomic_init(&rb->read_pos, 0);
    atomic_init(&rb->drop_until_pos, 0);
    atomic_init(&rb->io_callback_count, 0);
    atomic_init(&rb->io_underrun_count, 0);
    atomic_init(&rb->io_underrun_armed, 0);
    atomic_init(&rb->io_intentional_drain, 0);
    atomic_init(&rb->rt_fade_total_frames, 0);
    atomic_init(&rb->rt_fade_elapsed_frames, 0);
    return rb;
}

void pd_ring_destroy(PDRingBuffer *rb) {
    if (!rb) return;
    free(rb->buffer);
    free(rb);
}

// Hard reset: ONLY call when consumer IOProc is stopped!
void pd_ring_reset(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->io_underrun_armed, 0, memory_order_release);
    atomic_store_explicit(&rb->io_intentional_drain, 0, memory_order_release);
    atomic_store_explicit(&rb->rt_fade_total_frames, 0, memory_order_release);
    atomic_store_explicit(&rb->rt_fade_elapsed_frames, 0, memory_order_release);
    atomic_store_explicit(&rb->drop_until_pos, 0, memory_order_release);
    atomic_store_explicit(&rb->read_pos, 0, memory_order_release);
    atomic_store_explicit(&rb->write_pos, 0, memory_order_release);
}

// Lock-free flush safe to invoke while real-time CoreAudio IOProc consumer is actively running!
// Advances a monotonic drop cursor to current write_pos without ever mutating read_pos from outside the consumer,
// preventing unsigned underflow races on `w - r` and preserving whole-frame alignment.
void pd_ring_flush_lockfree(PDRingBuffer *rb) {
    // Disarm underrun tracking while producer refills after a seek or track-change flush.
    atomic_store_explicit(&rb->io_underrun_armed, 0, memory_order_release);
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    size_t cur_d = atomic_load_explicit(&rb->drop_until_pos, memory_order_relaxed);
    while ((ptrdiff_t)(w - cur_d) > 0) {
        if (atomic_compare_exchange_weak_explicit(
                &rb->drop_until_pos, &cur_d, w,
                memory_order_release, memory_order_relaxed)) {
            break;
        }
    }
}

size_t pd_ring_capacity(const PDRingBuffer *rb) {
    return rb->capacity;
}

size_t pd_ring_available_read(const PDRingBuffer *rb) {
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    size_t d = atomic_load_explicit(&rb->drop_until_pos, memory_order_acquire);
    size_t eff_r = ((ptrdiff_t)(d - r) > 0) ? d : r;
    ptrdiff_t avail = (ptrdiff_t)(w - eff_r);
    if (avail <= 0) return 0;
    if ((size_t)avail > rb->capacity) return rb->capacity;
    return (size_t)avail;
}

size_t pd_ring_available_write(const PDRingBuffer *rb) {
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    ptrdiff_t used = (ptrdiff_t)(w - r);
    if (used < 0 || (size_t)used >= rb->capacity) return 0;
    return rb->capacity - (size_t)used;
}

size_t pd_ring_write_aligned(PDRingBuffer *rb, const uint8_t *data, size_t len, size_t frame_stride) {
    if (frame_stride == 0) frame_stride = 1;
    if (len < frame_stride) return 0;
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    ptrdiff_t used = (ptrdiff_t)(w - r);
    if (used < 0 || (size_t)used >= rb->capacity) return 0;
    size_t avail = rb->capacity - (size_t)used;
    size_t to_write = len < avail ? len : avail;
    to_write = (to_write / frame_stride) * frame_stride;
    if (to_write == 0) return 0;

    size_t offset = w & rb->mask;
    size_t first = rb->capacity - offset;
    if (first > to_write) first = to_write;

    memcpy(rb->buffer + offset, data, first);
    if (to_write > first) {
        memcpy(rb->buffer, data + first, to_write - first);
    }

    atomic_store_explicit(&rb->io_intentional_drain, 0, memory_order_release);
    atomic_store_explicit(&rb->write_pos, w + to_write, memory_order_release);
    return to_write;
}

size_t pd_ring_read_aligned(PDRingBuffer *rb, uint8_t *out_data, size_t max_len, size_t frame_stride) {
    if (frame_stride == 0) frame_stride = 1;
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    size_t d = atomic_load_explicit(&rb->drop_until_pos, memory_order_acquire);
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    if ((ptrdiff_t)(d - r) > 0) {
        r = ((ptrdiff_t)(w - d) >= 0) ? d : w;
        atomic_store_explicit(&rb->read_pos, r, memory_order_release);
    }
    if (max_len < frame_stride) return 0;
    ptrdiff_t signed_avail = (ptrdiff_t)(w - r);
    if (signed_avail <= 0) return 0;
    size_t avail = (size_t)signed_avail;
    if (avail > rb->capacity) avail = rb->capacity;
    size_t to_read = max_len < avail ? max_len : avail;
    to_read = (to_read / frame_stride) * frame_stride;
    if (to_read == 0) return 0;

    size_t offset = r & rb->mask;
    size_t first = rb->capacity - offset;
    if (first > to_read) first = to_read;

    memcpy(out_data, rb->buffer + offset, first);
    if (to_read > first) {
        memcpy(out_data + first, rb->buffer, to_read - first);
    }

    atomic_store_explicit(&rb->read_pos, r + to_read, memory_order_release);
    return to_read;
}

size_t pd_ring_write(PDRingBuffer *rb, const uint8_t *data, size_t len) {
    return pd_ring_write_aligned(rb, data, len, 1);
}

size_t pd_ring_read(PDRingBuffer *rb, uint8_t *out_data, size_t len) {
    return pd_ring_read_aligned(rb, out_data, len, 1);
}

void pd_ring_record_io_callback(PDRingBuffer *rb) {
    atomic_fetch_add_explicit(&rb->io_callback_count, 1, memory_order_relaxed);
}

uint64_t pd_ring_io_callback_count(const PDRingBuffer *rb) {
    return atomic_load_explicit(&rb->io_callback_count, memory_order_acquire);
}

void pd_ring_reset_io_callback_count(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->io_callback_count, 0, memory_order_release);
}

void pd_ring_record_io_underrun(PDRingBuffer *rb) {
    atomic_fetch_add_explicit(&rb->io_underrun_count, 1, memory_order_relaxed);
}

uint64_t pd_ring_io_underrun_count(const PDRingBuffer *rb) {
    return atomic_load_explicit(&rb->io_underrun_count, memory_order_acquire);
}

void pd_ring_reset_io_underrun_count(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->io_underrun_count, 0, memory_order_release);
}

void pd_ring_arm_underrun_tracking(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->io_underrun_armed, 1, memory_order_release);
}

void pd_ring_disarm_underrun_tracking(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->io_underrun_armed, 0, memory_order_release);
}

bool pd_ring_is_underrun_tracking_armed(const PDRingBuffer *rb) {
    return atomic_load_explicit(&rb->io_underrun_armed, memory_order_acquire) != 0;
}

void pd_ring_set_intentional_drain(PDRingBuffer *rb, bool draining) {
    atomic_store_explicit(&rb->io_intentional_drain, draining ? 1u : 0u, memory_order_release);
    if (draining) {
        atomic_store_explicit(&rb->io_underrun_armed, 0, memory_order_release);
    }
}

bool pd_ring_is_intentional_drain(const PDRingBuffer *rb) {
    return atomic_load_explicit(&rb->io_intentional_drain, memory_order_acquire) != 0;
}

void pd_ring_arm_rt_fadeout(PDRingBuffer *rb, uint32_t total_frames) {
    if (total_frames == 0) {
        pd_ring_clear_rt_fadeout(rb);
        return;
    }
    // Idempotent for rapid multi-click skipping: if a fadeout is already running, let it finish cleanly
    // instead of resetting progress back to 100%.
    uint32_t existing = atomic_load_explicit(&rb->rt_fade_total_frames, memory_order_acquire);
    if (existing > 0) {
        return;
    }
    atomic_store_explicit(&rb->rt_fade_elapsed_frames, 0, memory_order_release);
    atomic_store_explicit(&rb->rt_fade_total_frames, total_frames, memory_order_release);
}

void pd_ring_clear_rt_fadeout(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->rt_fade_total_frames, 0, memory_order_release);
    atomic_store_explicit(&rb->rt_fade_elapsed_frames, 0, memory_order_release);
}

void pd_ring_get_rt_fadeout(const PDRingBuffer *rb, uint32_t *out_elapsed, uint32_t *out_total) {
    uint32_t total = atomic_load_explicit(&rb->rt_fade_total_frames, memory_order_acquire);
    uint32_t elapsed = atomic_load_explicit(&rb->rt_fade_elapsed_frames, memory_order_acquire);
    *out_total = total;
    *out_elapsed = elapsed;
}

void pd_ring_advance_rt_fadeout(PDRingBuffer *rb, uint32_t frames) {
    uint32_t total = atomic_load_explicit(&rb->rt_fade_total_frames, memory_order_acquire);
    if (total == 0) return;
    uint32_t cur = atomic_load_explicit(&rb->rt_fade_elapsed_frames, memory_order_relaxed);
    uint32_t next = (cur + frames > total) ? total : (cur + frames);
    atomic_store_explicit(&rb->rt_fade_elapsed_frames, next, memory_order_release);
}

bool pd_ring_is_rt_fadeout_active(const PDRingBuffer *rb) {
    return atomic_load_explicit(&rb->rt_fade_total_frames, memory_order_acquire) > 0;
}

bool pd_ring_is_rt_fadeout_complete(const PDRingBuffer *rb) {
    uint32_t total = atomic_load_explicit(&rb->rt_fade_total_frames, memory_order_acquire);
    if (total == 0) return false;
    uint32_t elapsed = atomic_load_explicit(&rb->rt_fade_elapsed_frames, memory_order_acquire);
    return elapsed >= total;
}
