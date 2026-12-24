#include "CAudioBridge.h"
#include <soxr.h>
#include <stdlib.h>

struct PDSoxrResampler {
    soxr_t soxr;
    int channels;
    bool is_float64;
};

PDSoxrResampler *pd_soxr_create_ex(double in_rate,
                                   double out_rate,
                                   int channels,
                                   PDSoxrQuality quality,
                                   bool minimum_phase,
                                   bool use_float64) {
    soxr_datatype_t dtype = use_float64 ? SOXR_FLOAT64_I : SOXR_FLOAT32_I;
    soxr_io_spec_t io_spec = soxr_io_spec(dtype, dtype);

    unsigned long recipe = SOXR_VHQ;
    unsigned long q_flags = 0;
    switch (quality) {
        case PD_SOXR_QUALITY_HQ:
            recipe = SOXR_HQ;
            break;
        case PD_SOXR_QUALITY_VHQ:
            recipe = SOXR_VHQ;
            q_flags |= SOXR_HI_PREC_CLOCK;
            break;
        case PD_SOXR_QUALITY_32BIT:
            recipe = SOXR_32_BITQ | SOXR_STEEP_FILTER;
            q_flags |= SOXR_HI_PREC_CLOCK | SOXR_DOUBLE_PRECISION;
            break;
    }
    if (use_float64) {
        q_flags |= SOXR_DOUBLE_PRECISION;
    }
    recipe |= (minimum_phase ? SOXR_MINIMUM_PHASE : SOXR_LINEAR_PHASE);

    soxr_quality_spec_t q_spec = soxr_quality_spec(recipe, q_flags);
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
    r->is_float64 = use_float64;
    return r;
}

PDSoxrResampler *pd_soxr_create(double in_rate,
                                double out_rate,
                                int channels,
                                bool minimum_phase) {
    return pd_soxr_create_ex(in_rate, out_rate, channels, PD_SOXR_QUALITY_VHQ, minimum_phase, false);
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

int pd_soxr_process_f64(PDSoxrResampler *r,
                        const double *in_buf,
                        size_t in_frames,
                        double *out_buf,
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
