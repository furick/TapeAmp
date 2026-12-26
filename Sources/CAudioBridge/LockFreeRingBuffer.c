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
    _Atomic uint64_t io_callback_count;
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
    atomic_init(&rb->io_callback_count, 0);
    return rb;
}

void pd_ring_destroy(PDRingBuffer *rb) {
    if (!rb) return;
    free(rb->buffer);
    free(rb);
}

void pd_ring_reset(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->read_pos, 0, memory_order_release);
    atomic_store_explicit(&rb->write_pos, 0, memory_order_release);
}

size_t pd_ring_capacity(const PDRingBuffer *rb) {
    return rb->capacity;
}

size_t pd_ring_available_read(const PDRingBuffer *rb) {
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    return w - r;
}

size_t pd_ring_available_write(const PDRingBuffer *rb) {
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    return rb->capacity - (w - r);
}

size_t pd_ring_write(PDRingBuffer *rb, const uint8_t *data, size_t len) {
    if (len == 0) return 0;
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    size_t avail = rb->capacity - (w - r);
    size_t to_write = len < avail ? len : avail;
    if (to_write == 0) return 0;

    size_t offset = w & rb->mask;
    size_t first = rb->capacity - offset;
    if (first > to_write) first = to_write;

    memcpy(rb->buffer + offset, data, first);
    if (to_write > first) {
        memcpy(rb->buffer, data + first, to_write - first);
    }

    atomic_store_explicit(&rb->write_pos, w + to_write, memory_order_release);
    return to_write;
}

size_t pd_ring_read(PDRingBuffer *rb, uint8_t *out_data, size_t len) {
    if (len == 0) return 0;
    size_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    size_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    size_t avail = w - r;
    size_t to_read = len < avail ? len : avail;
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

void pd_ring_record_io_callback(PDRingBuffer *rb) {
    atomic_fetch_add_explicit(&rb->io_callback_count, 1, memory_order_relaxed);
}

uint64_t pd_ring_io_callback_count(const PDRingBuffer *rb) {
    return atomic_load_explicit(&rb->io_callback_count, memory_order_acquire);
}

void pd_ring_reset_io_callback_count(PDRingBuffer *rb) {
    atomic_store_explicit(&rb->io_callback_count, 0, memory_order_release);
}
