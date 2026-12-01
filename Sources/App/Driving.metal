#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Motion on car_driving.jpg (1179 x 544 px): spinning wheels, the photo's own wind and dust flowing back,
// and the road line moving at the tyres' speed. `phase` 0..1 is one 1.44 s loop. All maths in photo pixels.

static float wheelLight(float2 P, float2 c, float2 rad, float2 hub, float phase) {
    float r = length((P - c) / rad);
    if (r > 1.35) return 0.0;
    float th = atan2((P.y - hub.y) / rad.y, (P.x - hub.x) / rad.x);
    float s = cos(5.0 * th + 6.2831853 * phase * 6.0 + r * 0.9);
    float m = smoothstep(0.14, 0.30, r) * (1.0 - smoothstep(0.82, 0.97, r));
    float up = max(s, 0.0), down = max(-s, 0.0);
    float g = (up * up * 46.0 - down * sqrt(down) * 24.0) * m;
    float rim = (r - 0.93) / 0.035, tyre = (r - 1.14) / 0.035;
    float a = max(cos(5.0 * th + 6.2831853 * phase * 6.0), 0.0);
    float b = max(cos(5.0 * th + 6.2831853 * phase * 6.0 + 1.7), 0.0);
    g += exp(-rim * rim) * pow(a, 6.0) * 18.0 + exp(-tyre * tyre) * pow(b, 6.0) * 9.0;
    return g / 255.0;
}

// Right-hand edge of the car's body at height y: nothing left of it moves with the wind.
static float bodyEdge(float y) {
    const float ys[12] = {185, 192, 210, 222, 240, 260, 290, 325, 345, 362, 372, 410};
    const float xs[12] = {865, 872, 897, 920, 945, 949, 947, 950, 942, 935, 931, 931};
    if (y <= ys[0]) return xs[0];
    for (int i = 1; i < 12; i++)
        if (y <= ys[i]) return mix(xs[i - 1], xs[i], (y - ys[i - 1]) / (ys[i] - ys[i - 1]));
    return xs[11];
}

static float3 flow(SwiftUI::Layer layer, float2 P, float k, float edge, float phase,
                   float len, float amp, float swirl) {
    float3 acc = float3(0.0);
    for (int i = 0; i < 2; i++) {
        float q = fract(phase * 4.0 + 0.5 * float(i));
        float w = 1.0 - abs(2.0 * q - 1.0);
        float sx = max(P.x - len * (q - 0.5), edge + 2.0);
        float sy = P.y + amp * sin(6.2831853 * (P.x / 110.0 - phase * 2.0 + P.y / 160.0)) * smoothstep(0.0, 60.0, P.x - edge)
                 + swirl * cos(6.2831853 * (P.x / 55.0 + P.y / 45.0 - phase * 2.0));
        acc += w * float3(layer.sample(float2(sx, sy) / k).rgb);
    }
    float pulse = 1.0 + 0.22 * sin(6.2831853 * (P.x / 90.0 - phase * 3.0 + P.y / 200.0));
    float3 bg = float3(24.0, 25.0, 28.0) / 255.0;
    return bg + (acc - bg) * pulse;
}

[[ stitchable ]] half4 drivingMotion(float2 position, SwiftUI::Layer layer, float width, float phase) {
    float k = 1179.0 / max(width, 1.0);
    float2 P = position * k;
    half4 original = layer.sample(position);
    float3 c = float3(original.rgb);

    c += float3(0.95, 0.97, 1.05) * wheelLight(P, float2(485, 378), float2(46, 57), float2(481, 379), phase);
    c += float3(0.95, 0.97, 1.05) * wheelLight(P, float2(891, 343), float2(30, 47), float2(888, 344), phase);

    if (P.x > 860.0 && P.y > 160.0 && P.y < 420.0) {
        float edge = bodyEdge(P.y);
        float freeAir = smoothstep(1.0, 16.0, P.x - edge);
        float wind = freeAir * smoothstep(160.0, 185.0, P.y) * (1.0 - smoothstep(262.0, 285.0, P.y))
                   * (1.0 - smoothstep(1130.0, 1175.0, P.x));
        float dust = freeAir * smoothstep(262.0, 290.0, P.y) * (1.0 - smoothstep(395.0, 420.0, P.y))
                   * (1.0 - smoothstep(1080.0, 1150.0, P.x));
        if (wind > 0.001) c = mix(c, flow(layer, P, k, edge, phase, 70.0, 4.5, 0.0), wind);
        if (dust > 0.001) c = mix(c, flow(layer, P, k, edge, phase, 48.0, 3.0, 3.0), dust);
    }

    float off = P.y - (431.0 - (P.x - 813.0) * 0.134);
    if (P.x > 740.0 && P.x < 1115.0 && abs(off) < 10.0) {
        float wipe = (1.0 - smoothstep(5.0, 9.0, abs(off))) * smoothstep(740.0, 765.0, P.x) * (1.0 - smoothstep(1090.0, 1115.0, P.x));
        float3 road = 0.5 * (float3(layer.sample(position - float2(0.0, 11.0 / k)).rgb)
                           + float3(layer.sample(position + float2(0.0, 11.0 / k)).rgb));
        c = mix(c, road, wipe);
        float t = fract((P.x - phase * 450.0) / 150.0);
        float dash = smoothstep(0.0, 0.10, t) * (1.0 - smoothstep(0.50, 0.66, t));
        float h = off / (3.2 - clamp((P.x - 760.0) / 320.0, 0.0, 1.0));
        float a = exp(-h * h * h * h) * dash * smoothstep(745.0, 850.0, P.x) * (1.0 - smoothstep(1000.0, 1090.0, P.x)) * 0.92;
        c = mix(c, float3(150.0, 150.0, 154.0) / 255.0, a);
    }
    return half4(half3(clamp(c, 0.0, 1.0)), original.a);
}
