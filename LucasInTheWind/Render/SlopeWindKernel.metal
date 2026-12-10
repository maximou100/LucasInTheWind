//
//  SlopeWindKernel.metal
//  LucasInTheWind
//
//  Per-pixel slope wind (03 §3, §6) and colour (03 §9). The CPU path in SlopeWindMath is the oracle.
//

#include <metal_stdlib>
using namespace metal;

// Must match `OverlayParams` in OverlayRenderer.swift (all 4-byte fields, same order).
struct OverlayParams {
    uint width;
    uint height;
    uint windWidth;
    uint windHeight;
    uint mode;            // 0 = up/down, 1 = cross
    uint kiteFilterOn;
    float fullScale;
    float minSpeed;
    float maxSpeed;
    float minSlope;
    float maxSlope;
    float maxOffUpslope;
    float flatSlope;
};

struct SlopeSample {
    bool valid;           // terrain and wind both present
    bool flat;
    bool kite;
    float up;
    float cross;
    float slope;
};

// NaN test on the bits: MTL_FAST_MATH lets the compiler assume isnan() is always false.
static bool isNaNBits(float x) {
    return (as_type<uint>(x) & 0x7FFFFFFFu) > 0x7F800000u;
}

static bool anyNaN(float2 v) {
    return isNaNBits(v.x) || isNaNBits(v.y);
}

// Bilinear wind at an output pixel; false if any of the four neighbours is NaN (no data).
static bool sampleWind(device const float2 *wind, constant OverlayParams &p, uint2 gid, thread float2 &result) {
    float fx = (float(gid.x) + 0.5f) / float(p.width) * float(p.windWidth) - 0.5f;
    float fy = (float(gid.y) + 0.5f) / float(p.height) * float(p.windHeight) - 0.5f;
    fx = clamp(fx, 0.0f, float(p.windWidth - 1));
    fy = clamp(fy, 0.0f, float(p.windHeight - 1));
    uint x0 = uint(floor(fx)), y0 = uint(floor(fy));
    uint x1 = min(x0 + 1, p.windWidth - 1), y1 = min(y0 + 1, p.windHeight - 1);
    float tx = fx - float(x0), ty = fy - float(y0);
    float2 a = wind[y0 * p.windWidth + x0], b = wind[y0 * p.windWidth + x1];
    float2 c = wind[y1 * p.windWidth + x0], d = wind[y1 * p.windWidth + x1];
    if (anyNaN(a) || anyNaN(b) || anyNaN(c) || anyNaN(d)) {
        return false;
    }
    result = mix(mix(a, b, tx), mix(c, d, tx), ty);
    return true;
}

static SlopeSample evaluate(device const float4 *terrain, device const float2 *wind,
                            constant OverlayParams &p, uint2 gid) {
    SlopeSample s = { false, false, false, 0.0f, 0.0f, 0.0f };
    float4 t = terrain[gid.y * p.width + gid.x];
    float2 uv;
    if (isNaNBits(t.z) || !sampleWind(wind, p, gid, uv)) {
        return s;
    }
    s.valid = true;
    s.slope = t.z;
    float speed = length(uv);
    float off = 180.0f;
    if (t.z < p.flatSlope) {
        s.flat = true;
    } else {
        s.up = -(uv.x * t.x + uv.y * t.y);
        s.cross = -uv.x * t.y + uv.y * t.x;
        if (speed > 0.0f) {
            off = acos(clamp(s.up / speed, -1.0f, 1.0f)) * (180.0f / M_PI_F);
        }
    }
    s.kite = !s.flat && speed > 0.0f
        && speed >= p.minSpeed && speed <= p.maxSpeed
        && t.z >= p.minSlope && t.z <= p.maxSlope
        && off <= p.maxOffUpslope;
    return s;
}

static float4 hexColor(uint rgb, float alpha) {
    return float4(float((rgb >> 16) & 0xFF) / 255.0f, float((rgb >> 8) & 0xFF) / 255.0f,
                  float(rgb & 0xFF) / 255.0f, alpha);
}

kernel void slopeWindColor(device const float4 *terrain [[buffer(0)]],
                           device const float2 *wind [[buffer(1)]],
                           device uchar4 *out [[buffer(2)]],
                           constant OverlayParams &p [[buffer(3)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= p.width || gid.y >= p.height) { return; }
    SlopeSample s = evaluate(terrain, wind, p, gid);
    float4 color = float4(0.0f);   // no data: fully transparent
    if (s.valid) {
        if (s.flat) {
            color = hexColor(0xE8D9A8, 0.25f);
        } else {
            float c = p.mode == 0 ? s.up : s.cross;
            float t = smoothstep(0.05f, 1.0f, fabs(c) / p.fullScale);
            uint target = p.mode == 0 ? (c > 0.0f ? 0xE66100 : 0x3B6FB6)
                                      : (c > 0.0f ? 0x5E3C99 : 0x1B9E77);
            color = mix(hexColor(0xF2F2F2, 0.15f), hexColor(target, 1.0f), t);
        }
        if (p.kiteFilterOn != 0 && !s.kite) {
            color.a *= 0.25f;
        }
    }
    // Premultiplied RGBA8 for the CGImage handed to MapLibre.
    out[gid.y * p.width + gid.x] = uchar4(round(float4(color.rgb * color.a, color.a) * 255.0f));
}

// Debug mode (03 §8 GPU acceptance): numbers, not colours. (up, cross, slope, kite 0/1); NaN when no data.
kernel void slopeWindDebug(device const float4 *terrain [[buffer(0)]],
                           device const float2 *wind [[buffer(1)]],
                           device float4 *out [[buffer(2)]],
                           constant OverlayParams &p [[buffer(3)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= p.width || gid.y >= p.height) { return; }
    SlopeSample s = evaluate(terrain, wind, p, gid);
    out[gid.y * p.width + gid.x] = s.valid ? float4(s.up, s.cross, s.slope, s.kite ? 1.0f : 0.0f)
                                           : float4(as_type<float>(0x7FC00000u));
}
