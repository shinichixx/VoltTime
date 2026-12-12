#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Motion on car_driving.jpg (756 x 1344 px, build 287), all maths in photo pixels. One speed (km/h) drives everything.
// DriveSpeed's `s` (distance travelled) and speeds are in the old photo's pixels; SC turns them into this photo's
// (wheelbase 322 px here, 406 px before), so the road and wind move at the same speed for the car's size.
// The trail follows the road's perspective (vanishing point VP). At 0 km/h the photo is untouched.

constant float SC = 0.793;
constant float2 VP = float2(1950.0, 655.0);
constant float TAU = 6.2831853;

// Right-hand edge of the car's body at height y: nothing left of it moves with the wind.
static float bodyEdge(float y) {
    const float ys[12] = {600, 615, 630, 650, 665, 680, 700, 720, 740, 760, 780, 800};
    const float xs[12] = {590, 612, 630, 648, 663, 670, 672, 671, 668, 662, 655, 650};
    if (y <= ys[0]) return xs[0];
    for (int i = 1; i < 12; i++)
        if (y <= ys[i]) return mix(xs[i - 1], xs[i], (y - ys[i - 1]) / (ys[i] - ys[i - 1]));
    return xs[11];
}

static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

// Streak noise (in old-photo pixels): cells 60 px along (10 per 600 px loop) and 5 px across.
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

// Distance (px, across) from a painted lane line y = y0 + slope * x.
static float lineOff(float2 P, float y0, float slope) { return P.y - (y0 + slope * P.x); }

[[ stitchable ]] half4 drivingMotion(float2 position, SwiftUI::Layer layer, float width,
                                     float s, float kmh, float angle, float glint) {
    float k = 756.0 / max(width, 1.0);
    float2 P = position * k;
    half4 original = layer.sample(position);
    float3 c = float3(original.rgb);
    float on = smoothstep(0.0, 10.0, kmh);
    float sn = s * SC;                       // distance travelled, this photo's pixels

    // Wheels: slow speeds turn the spokes; quick speeds blur them (sharp spokes would seem to run backwards).
    float quick = smoothstep(30.0, 45.0, kmh);
    float blur = min(TAU * (kmh / 3.6 / 2.1) / 60.0 * 1.2, 1.4);
    float turn = angle * (1.0 - quick);
    c = wheel(layer, c, P, k, float2(305, 788), float2(36, 44), float2(304, 790), turn, blur, glint, quick);
    c = wheel(layer, c, P, k, float2(627, 762), float2(23, 32), float2(626, 764), turn, blur, glint, quick);

    // Wind behind the boot, along the road's perspective.
    float edge = bodyEdge(P.y);
    float wind = smoothstep(1.0, 19.0, P.x - edge) * smoothstep(590.0, 612.0, P.y)
              * (1.0 - smoothstep(800.0, 822.0, P.y)) * on;
    if (P.x > 585.0 && wind > 0.001) {
        float dist = length(P - VP);
        float len = max(90.0, kmh * 1.15) * SC;
        float3 acc = float3(0.0);
        for (int i = 0; i < 24; i++) {
            float2 q = VP + (P - VP) * (1.0 + len * float(i) / 23.0 / dist);
            float x = max(q.x, edge + 2.0);
            float y = VP.y + (q.y - VP.y) * (x - VP.x) / (q.x - VP.x);
            acc += float3(layer.sample(float2(x, y) / k).rgb);
        }
        float across = VP.y + (P.y - VP.y) * (720.0 - VP.x) / (P.x - VP.x);
        float gain = 0.25 + 0.3 * min(kmh, 100.0) / 100.0;
        c = mix(c, acc / 24.0 * (1.0 + (streak((-dist - sn) / SC, across / SC) - 0.12) * gain), wind);
    }

    // The photo's own lane lines are wiped while moving; the dotted lines are drawn below.
    float step = 50.0 * kmh / 60.0 * SC;     // photo px per frame
    float near = lineOff(P, 914.3, -0.1425);                 // the line in front of the car, left
    float far = lineOff(P, 922.6, -0.15);                    // the far line showing behind the boot, right
    float farL = lineOff(P, 808.4, -0.079);                  // the far line ahead of the bonnet, left
    if (P.x < 205.0 && abs(near) < 9.0) {
        float wipe = (1.0 - smoothstep(3.5, 6.0, abs(near))) * (1.0 - smoothstep(180.0, 205.0, P.x)) * on;
        float3 road = 0.5 * (float3(layer.sample(position - float2(0.0, 9.0 / k)).rgb)
                           + float3(layer.sample(position + float2(0.0, 9.0 / k)).rgb));
        c = mix(c, road, wipe);
    }
    if (P.x > 690.0 && abs(far) < 6.0) {
        float wipe = (1.0 - smoothstep(2.0, 4.0, abs(far))) * smoothstep(690.0, 705.0, P.x) * on;
        float3 road = 0.5 * (float3(layer.sample(position - float2(0.0, 6.0 / k)).rgb)
                           + float3(layer.sample(position + float2(0.0, 6.0 / k)).rgb));
        c = mix(c, road, wipe);
    }

    if (P.x < 76.0 && abs(farL) < 5.0) {
        float wipe = (1.0 - smoothstep(1.5, 3.0, abs(farL))) * (1.0 - smoothstep(60.0, 76.0, P.x)) * on;
        float3 road = 0.5 * (float3(layer.sample(position - float2(0.0, 5.0 / k)).rgb)
                           + float3(layer.sample(position + float2(0.0, 5.0 / k)).rgb));
        c = mix(c, road, wipe);
    }

    // Faint, soft swirling wake behind the boot.
    float L = P.x - 674.0;
    if (L > 0.0 && L < 168.0 && P.y > 652.0 && P.y < 804.0) {
        const float4 lines[4] = {float4(693, 701, 0.50, 0.0), float4(720, 714, 0.55, 2.1),
                                 float4(748, 740, 0.55, 4.2), float4(775, 762, 0.45, 1.0)};
        float pulse = 0.0;
        for (int j = 0; j < 6; j++) {
            float t = fract((L - sn + step * float(j) / 6.0) / 476.0);
            if (t < 0.45) pulse += (t / 0.45) * (t / 0.45);
        }
        float ends = clamp(L / 63.0, 0.0, 1.0) * clamp((168.0 - L) / 95.0, 0.0, 1.0);
        float grow = clamp(L / 71.0, 0.0, 1.0);
        float wake = 0.0;
        for (int i = 0; i < 4; i++) {
            float4 w = lines[i];
            float mid = (w.x * 2.0 + w.y) / 3.0;
            float y = L < 40.0 ? mix(w.x, mid, L / 40.0)
                    : L < 95.0 ? mix(mid, w.y - 3.0, (L - 40.0) / 55.0)
                    : mix(w.y - 3.0, w.y - 11.0, (L - 95.0) / 73.0);
            y += 10.3 * grow * sin(TAU * (L - sn) / 119.0 + w.w);
            float e = (P.y - y) / 9.5;
            wake += w.z * exp(-0.5 * e * e);
        }
        float a = clamp(wake * 0.21 * ends * (0.12 + 0.88 * pulse / 6.0) * on, 0.0, 1.0);
        c = mix(c, float3(215.0, 232.0, 245.0) / 255.0, a);
    }
    // Stopped (in D / R / N): the photo as it is; the motion takes over by 10 km/h.
    c = mix(float3(original.rgb), c, on);

    // The dotted lane lines: still at 0 km/h, then moving at the road's speed (period 238 px, no strobing to 160 km/h).
    const float3 paint = float3(145.0, 145.0, 152.0) / 255.0;
    if (P.x < 200.0 && abs(near) < 7.0) {
        float dash = 0.0;
        for (int j = 0; j < 12; j++) {
            float t = fract((P.x + 60.0 - sn + step * float(j) / 12.0) / 238.0);
            dash += smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.35, 0.47, t));
        }
        float h = near / 3.0;
        float fade = clamp((200.0 - P.x) / 50.0, 0.0, 1.0);
        c = mix(c, paint, exp(-h * h * h * h) * fade * 0.85 * dash / 12.0);
    }
    if (P.x > 692.0 && abs(far) < 4.0) {
        float dash = 0.0;
        for (int j = 0; j < 12; j++) {
            float t = fract((P.x - 700.0 - sn + step * float(j) / 12.0) / 238.0);
            dash += smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.35, 0.47, t));
        }
        float h = far / 1.7;
        float fade = clamp((P.x - 692.0) / 15.0, 0.0, 1.0);
        c = mix(c, paint, exp(-h * h * h * h) * fade * 0.8 * dash / 12.0);
    }
    if (P.x < 74.0 && abs(farL) < 4.0) {
        float dash = 0.0;
        for (int j = 0; j < 12; j++) {
            float t = fract((P.x + 150.0 - sn + step * float(j) / 12.0) / 238.0);
            dash += smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.35, 0.47, t));
        }
        float h = farL / 1.4;
        float fade = clamp((74.0 - P.x) / 18.0, 0.0, 1.0);
        c = mix(c, paint, exp(-h * h * h * h) * fade * 0.7 * dash / 12.0);
    }
    return half4(half3(clamp(c, 0.0, 1.0)), original.a);
}
