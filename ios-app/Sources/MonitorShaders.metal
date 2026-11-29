#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

struct MonitorUniforms {
    int vlogAssist;       // 0=off, 1=V-Log L -> Rec.709 preview
    int peakingMode;      // 0=off, 1=red, 2=green, 3=cyan, 4=yellow
    float peakingThresh;  // 0.08..0.35
    int zebraMode;        // 0=off, 1=90%, 2=95%, 3=100%
    int falseColor;       // 0=off, 1=IRE false color map
    int frameGuide;       // 0=off, 1=2.39, 2=2.00, 3=1.85, 4=9:16, 5=4:5, 6=1:1, 7=thirds
    float time;
    float videoAspect;    // video width / height
    float viewAspect;     // drawable width / height
};

vertex VertexOut monitor_vertex(
    uint vid [[vertex_id]],
    constant MonitorUniforms &u [[buffer(0)]]
) {
    const float2 pos[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    float sx = 1.0;
    float sy = 1.0;
    if (u.viewAspect > 0.0 && u.videoAspect > 0.0) {
        if (u.videoAspect > u.viewAspect) {
            sy = u.viewAspect / u.videoAspect;
        } else {
            sx = u.videoAspect / u.viewAspect;
        }
    }
    VertexOut out;
    out.position = float4(pos[vid].x * sx, pos[vid].y * sy, 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

static inline float luma(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

// Lightweight real-time V-Log L -> Rec.709 viewing transform
static inline float3 vlogToRec709(float3 c) {
    // Expand V-Log black floor (~0.125) and white ceiling (~0.80) + gentle filmic S-curve
    float3 x = clamp((c - 0.125) / 0.68, 0.0, 1.0);
    float3 s = x * x * (3.0 - 2.0 * x);
    float3 blended = mix(x, s, 0.55);
    float y = luma(blended);
    // Boost saturation gently for Rec.709 preview
    return clamp(mix(float3(y), blended, 1.38), 0.0, 1.0);
}

static inline float3 falseColorMap(float y) {
    if (y < 0.05) return float3(0.35, 0.0, 0.55);  // crushed blacks (purple)
    if (y < 0.18) return float3(0.05, 0.25, 0.90); // deep shadows (blue)
    if (y < 0.38) return float3(0.10, 0.65, 0.75); // shadows (teal)
    if (y < 0.52) return float3(0.15, 0.80, 0.20); // middle gray ~42-50 IRE (green)
    if (y < 0.68) return float3(0.95, 0.55, 0.70); // skin tones ~55-68 IRE (pink)
    if (y < 0.85) return float3(0.75, 0.75, 0.75); // light gray
    if (y < 0.95) return float3(0.98, 0.85, 0.10); // near highlight (yellow)
    return float3(0.98, 0.10, 0.10);               // clipping (red)
}

fragment float4 monitor_fragment(
    VertexOut in [[stage_in]],
    texture2d<float> tex [[texture(0)]],
    constant MonitorUniforms &u [[buffer(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float3 c = tex.sample(s, in.uv).rgb;

    if (u.vlogAssist != 0) {
        c = vlogToRec709(c);
    }

    float y = luma(c);

    if (u.falseColor != 0) {
        c = falseColorMap(y);
    }

    // Real-time 3x3 Sobel Focus Peaking
    if (u.peakingMode != 0) {
        float2 px = float2(1.0 / float(tex.get_width()), 1.0 / float(tex.get_height()));
        float tl = luma(tex.sample(s, in.uv + float2(-px.x, -px.y)).rgb);
        float t  = luma(tex.sample(s, in.uv + float2( 0.0,  -px.y)).rgb);
        float tr = luma(tex.sample(s, in.uv + float2( px.x, -px.y)).rgb);
        float l  = luma(tex.sample(s, in.uv + float2(-px.x,  0.0 )).rgb);
        float r  = luma(tex.sample(s, in.uv + float2( px.x,  0.0 )).rgb);
        float bl = luma(tex.sample(s, in.uv + float2(-px.x,  px.y)).rgb);
        float b  = luma(tex.sample(s, in.uv + float2( 0.0,   px.y)).rgb);
        float br = luma(tex.sample(s, in.uv + float2( px.x,  px.y)).rgb);

        float gx = -tl - 2.0 * l - bl + tr + 2.0 * r + br;
        float gy = -tl - 2.0 * t - tr + bl + 2.0 * b + br;
        float mag = sqrt(gx * gx + gy * gy);
        if (mag > u.peakingThresh) {
            float3 pcol = float3(1.0, 0.15, 0.15);
            if (u.peakingMode == 2) pcol = float3(0.15, 1.0, 0.35);
            else if (u.peakingMode == 3) pcol = float3(0.10, 0.95, 1.0);
            else if (u.peakingMode == 4) pcol = float3(1.0, 0.90, 0.10);
            c = mix(c, pcol, 0.85);
        }
    }

    // Animated Overexposure Zebras
    if (u.zebraMode != 0) {
        float zt = (u.zebraMode == 1) ? 0.90 : (u.zebraMode == 2 ? 0.95 : 0.985);
        if (y >= zt) {
            float stripe = sin((in.position.x + in.position.y) * 0.45 + u.time * 6.0);
            if (stripe > 0.0) c = float3(0.05, 0.05, 0.05);
        }
    }

    // Aspect-Ratio Frame Guides
    if (u.frameGuide != 0) {
        float targetAspect = 0.0;
        if (u.frameGuide == 1) targetAspect = 2.39;
        else if (u.frameGuide == 2) targetAspect = 2.00;
        else if (u.frameGuide == 3) targetAspect = 1.85;
        else if (u.frameGuide == 4) targetAspect = 9.0 / 16.0;
        else if (u.frameGuide == 5) targetAspect = 4.0 / 5.0;
        else if (u.frameGuide == 6) targetAspect = 1.0;

        if (u.frameGuide == 7) {
            // Rule of Thirds
            bool lineX = abs(in.uv.x - 0.3333) < 0.002 || abs(in.uv.x - 0.6667) < 0.002;
            bool lineY = abs(in.uv.y - 0.3333) < 0.003 || abs(in.uv.y - 0.6667) < 0.003;
            if (lineX || lineY) c = mix(c, float3(1.0, 1.0, 1.0), 0.75);
        } else if (targetAspect > 0.0) {
            if (targetAspect > u.videoAspect) {
                float hFrac = u.videoAspect / targetAspect;
                float margin = (1.0 - hFrac) * 0.5;
                if (in.uv.y < margin || in.uv.y > 1.0 - margin) c *= 0.38;
                if (abs(in.uv.y - margin) < 0.003 || abs(in.uv.y - (1.0 - margin)) < 0.003)
                    c = float3(1.0, 0.85, 0.25);
            } else {
                float wFrac = targetAspect / u.videoAspect;
                float margin = (1.0 - wFrac) * 0.5;
                if (in.uv.x < margin || in.uv.x > 1.0 - margin) c *= 0.38;
                if (abs(in.uv.x - margin) < 0.0025 || abs(in.uv.x - (1.0 - margin)) < 0.0025)
                    c = float3(1.0, 0.85, 0.25);
            }
        }
    }

    return float4(c, 1.0);
}
