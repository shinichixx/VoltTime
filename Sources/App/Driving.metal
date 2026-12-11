#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Motion on car_driving.jpg (1179 x 544 px), all maths in photo pixels. One speed (km/h) drives everything:
// 80 km/h = 4000 px/s. `s` = distance travelled, wrapped at 3000 px (road 500 and wake 600/150 divide it).
// The trail follows the road's perspective (vanishing point VP). At 0 km/h the photo is untouched.

constant float2 VP = float2(2490.0, 206.0);
constant float TAU = 6.2831853;

// Right-hand edge of the car's body at height y: nothing left of it moves with the wind.
static float bodyEdge(float y) {
    const float ys[12] = {185, 192, 210, 222, 240, 260, 290, 325, 345, 362, 372, 410};
    const float xs[12] = {865, 872, 897, 920, 945, 949, 947, 950, 942, 935, 931, 931};
    if (y <= ys[0]) return xs[0];
    for (int i = 1; i < 12; i++)
        if (y <= ys[i]) return mix(xs[i - 1], xs[i], (y - ys[i - 1]) / (ys[i] - ys[i - 1]));
    return xs[11];
}

static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

// Streak noise: cells 60 px along (10 per 600 px loop) and 5 px across.
static float streak(float along, float across) {
    float2 q = float2(fract(along / 600.0) * 10.0, across / 5.0);
    float2 i = floor(q), f = q - i;
    float x0 = i.x - 10.0 * floor(i.x / 10.0), x1 = (i.x + 1.0) - 10.0 * floor((i.x + 1.0) / 10.0);
    float n = mix(mix(hash(float2(x0, i.y)), hash(float2(x1, i.y)), f.x),
                  mix(hash(float2(x0, i.y + 1.0)), hash(float2(x1, i.y + 1.0)), f.x), f.y);
    return clamp((n - 0.55) * 2.6, 0.0, 1.0);
}

static float3 wheel(SwiftUI::Layer layer, float3 c, float2 P, float k, float2 centre, float2 rad, float2 hub,
                    float angle, float blur, float glint, float quick) {
    float2 d = (P - hub) / rad;
    float r = length(d);
    if (r > 1.02 || length((P - centre) / rad) > 1.35) return c;
    float th = atan2(d.y, d.x);
    float m = smoothstep(0.12, 0.25, r) * (1.0 - smoothstep(0.9, 1.02, r));
    float3 acc = float3(0.0);
    for (int i = 0; i < 15; i++) {
        float a = th + angle + blur * (float(i) / 14.0 - 0.5);
        acc += float3(layer.sample((hub + rad * r * float2(cos(a), sin(a))) / k).rgb);
    }
    c = mix(c, acc / 15.0, m);
    float h = (r - 0.6) / 0.3;
    return c + pow(max(cos(2.0 * th - glint), 0.0), 4.0) * exp(-h * h) * (14.0 / 255.0) * m * quick;
}

[[ stitchable ]] half4 drivingMotion(float2 position, SwiftUI::Layer layer, float width,
                                     float s, float kmh, float angle, float glint,
                                     texture2d<half> still) {
    float k = 1179.0 / max(width, 1.0);
    float2 P = position * k;
    half4 original = layer.sample(position);
    float3 c = float3(original.rgb);
    float on = smoothstep(0.0, 10.0, kmh);

    // Wheels: slow speeds turn the spokes; quick speeds blur them (sharp spokes would seem to run backwards).
    float quick = smoothstep(30.0, 45.0, kmh);
    float blur = min(TAU * (kmh / 3.6 / 2.1) / 60.0 * 1.2, 1.4);
    float turn = angle * (1.0 - quick);
    c = wheel(layer, c, P, k, float2(485, 378), float2(46, 57), float2(481, 379), turn, blur, glint, quick);
    c = wheel(layer, c, P, k, float2(891, 343), float2(30, 47), float2(888, 344), turn, blur, glint, quick);

    float edge = bodyEdge(P.y);
    float wind = smoothstep(1.0, 24.0, P.x - edge) * smoothstep(160.0, 190.0, P.y)
              * (1.0 - smoothstep(395.0, 425.0, P.y)) * (1.0 - smoothstep(1100.0, 1170.0, P.x)) * on;
    if (P.x > 860.0 && wind > 0.001) {
        float dist = length(P - VP);
        float len = max(90.0, kmh * 1.15);
        float3 acc = float3(0.0);
        for (int i = 0; i < 24; i++) {
            float2 q = VP + (P - VP) * (1.0 + len * float(i) / 23.0 / dist);
            float x = max(q.x, edge + 2.0);
            float y = VP.y + (q.y - VP.y) * (x - VP.x) / (q.x - VP.x);
            acc += float3(layer.sample(float2(x, y) / k).rgb);
        }
        float across = VP.y + (P.y - VP.y) * (1000.0 - VP.x) / (P.x - VP.x);
        float gain = 0.25 + 0.3 * min(kmh, 100.0) / 100.0;
        c = mix(c, acc / 24.0 * (1.0 + (streak(-dist - s, across) - 0.12) * gain), wind);
    }

    float step = 50.0 * kmh / 60.0;   // photo px per frame
    float off = P.y - (431.0 - (P.x - 813.0) * 0.134);
    if (P.x > 740.0 && P.x < 1115.0 && abs(off) < 10.0) {
        float wipe = (1.0 - smoothstep(5.0, 9.0, abs(off))) * smoothstep(740.0, 765.0, P.x)
                   * (1.0 - smoothstep(1090.0, 1115.0, P.x)) * on;
        float3 road = 0.5 * (float3(layer.sample(position - float2(0.0, 11.0 / k)).rgb)
                           + float3(layer.sample(position + float2(0.0, 11.0 / k)).rgb));
        c = mix(c, road, wipe);
        // The photo's own line is wiped here; the dotted line is drawn below.
    }

    // Faint, soft swirling wake behind the boot.
    float L = P.x - 950.0;
    if (L > 0.0 && L < 212.0 && P.y > 215.0 && P.y < 400.0) {
        const float4 lines[4] = {float4(258, 268, 0.50, 0.0), float4(292, 285, 0.55, 2.1),
                                 float4(328, 318, 0.55, 4.2), float4(362, 345, 0.45, 1.0)};
        float pulse = 0.0;
        for (int j = 0; j < 6; j++) {
            float t = fract((L - s + step * float(j) / 6.0) / 600.0);
            if (t < 0.45) pulse += (t / 0.45) * (t / 0.45);
        }
        float ends = clamp(L / 80.0, 0.0, 1.0) * clamp((212.0 - L) / 120.0, 0.0, 1.0);
        float grow = clamp(L / 90.0, 0.0, 1.0);
        float wake = 0.0;
        for (int i = 0; i < 4; i++) {
            float4 w = lines[i];
            float mid = (w.x * 2.0 + w.y) / 3.0;
            float y = L < 50.0 ? mix(w.x, mid, L / 50.0)
                    : L < 120.0 ? mix(mid, w.y - 4.0, (L - 50.0) / 70.0)
                    : mix(w.y - 4.0, w.y - 14.0, (L - 120.0) / 90.0);
            y += 13.0 * grow * sin(TAU * (L - s) / 150.0 + w.w);
            float e = (P.y - y) / 12.0;
            wake += w.z * exp(-0.5 * e * e);
        }
        float a = clamp(wake * 0.21 * ends * (0.12 + 0.88 * pulse / 6.0) * on, 0.0, 1.0);
        c = mix(c, float3(215.0, 232.0, 245.0) / 255.0, a);
    }
    // Stopped (in D / R / N): the clean photo, no trail or dust; it gives way to the moving one by 10 km/h.
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 uv = P / float2(1179.0, 544.0);
    c = mix(float3(still.sample(smooth, uv).rgb), c, on);

    // The dotted road line: still at 0 km/h, then moving at the road's speed (period 300 px, no strobing to 160 km/h).
    if (P.x > 150.0 && P.x < 1110.0 && abs(off) < 8.0) {
        float dash = 0.0;
        for (int j = 0; j < 12; j++) {
            float t = fract((P.x - 40.0 - s + step * float(j) / 12.0) / 300.0);
            dash += smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.35, 0.47, t));
        }
        float h = off / (3.2 - clamp((P.x - 760.0) / 320.0, 0.0, 1.0));
        float fade = clamp((P.x - 150.0) / 300.0, 0.0, 1.0) * clamp((1110.0 - P.x) / 220.0, 0.0, 1.0);
        c = mix(c, float3(178.0, 178.0, 180.0) / 255.0, exp(-h * h * h * h) * fade * 0.8 * dash / 12.0);
    }
    return half4(half3(clamp(c, 0.0, 1.0)), original.a);
}
