#include "CAudioBridge.h"
#include <soxr.h>
#include <stdlib.h>

struct PDSoxrResampler {
    soxr_t soxr;
    int channels;
};

PDSoxrResampler *pd_soxr_create(double in_rate,
                                double out_rate,
                                int channels,
                                bool minimum_phase) {
    soxr_io_spec_t io_spec = soxr_io_spec(SOXR_FLOAT32_I, SOXR_FLOAT32_I);
    unsigned long flags = SOXR_VHQ | (minimum_phase ? SOXR_MINIMUM_PHASE : SOXR_LINEAR_PHASE);
    soxr_quality_spec_t q_spec = soxr_quality_spec(flags, 0);
    soxr_runtime_spec_t r_spec = soxr_runtime_spec(1); // Single-threaded to keep overhead minimal

    soxr_error_t err = NULL;
    soxr_t s = soxr_create(in_rate, out_rate, (unsigned)channels, &err, &io_spec, &q_spec, &r_spec);
    if (err || !s) {
        if (s) soxr_delete(s);
        return NULL;
    }

    PDSoxrResampler *r = (PDSoxrResampler *)calloc(1, sizeof(PDSoxrResampler));
    if (!r) {
        soxr_delete(s);
        return NULL;
    }
    r->soxr = s;
    r->channels = channels;
    return r;
}

int pd_soxr_process_f32(PDSoxrResampler *r,
                        const float *in_buf,
                        size_t in_frames,
                        float *out_buf,
                        size_t out_capacity_frames,
                        size_t *out_in_consumed) {
    size_t idone = 0;
    size_t odone = 0;
    soxr_error_t err = soxr_process(r->soxr,
                                    in_buf, in_frames, &idone,
                                    out_buf, out_capacity_frames, &odone);
    if (out_in_consumed) *out_in_consumed = idone;
    if (err) return -1;
    return (int)odone;
}

void pd_soxr_reset(PDSoxrResampler *r) {
    if (r && r->soxr) {
        soxr_clear(r->soxr);
    }
}

void pd_soxr_destroy(PDSoxrResampler *r) {
    if (!r) return;
    if (r->soxr) soxr_delete(r->soxr);
    free(r);
}
