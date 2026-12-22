// The water under the gate. Wave speed, wave slope and Fresnel follow gokayfem/shader-skills (MIT licence).
// Each line of light is five minutes of work. u: 0 size,scale,time · 1 shut,bar,selected,hover · 2 selected colour ·
// 3-5 line widths · 6-8 selected agent's share · 9-16 ripples (x, z, start, height) · 17-22 agents (x, y, radius, strength) · 23-28 their colours
#include <metal_stdlib>
using namespace metal;
constant float TAU = 6.2831853, H = 1.6, F = 900.0;

struct Pixel { float4 at [[position]]; };
vertex Pixel plane(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }

static float speed(float k) { float e = exp(-6.0 * k); return sqrt(9.81 * k * (1 - e) / (1 + e)); }
static float2 wave(float2 p, float2 dir, float len, float amp, float foot, float t) {
    dir = normalize(dir); float k = TAU / len;
    return amp * smoothstep(1.6, 5.0, len / foot) * k * cos(k * dot(dir, p) - speed(k) * t) * dir;
}
static float fresnel(float c) {
    float ct = sqrt(max(0.0, 1 - (1 - c * c) / 1.777));
    float a = (c - 1.333 * ct) / (c + 1.333 * ct), b = (1.333 * c - ct) / (1.333 * c + ct);
    return .5 * (a * a + b * b);
}
static float hash(float2 p) {
    uint2 q = uint2(int2(floor(p))); uint v = q.x + (q.y * 747796405u + 2891336453u);
    v = ((v >> ((v >> 28u) + 4u)) ^ v) * 277803737u; return float((v >> 22u) ^ v) / 4294967295.0;
}
// What the water reflects: night, moon, gate, bar and the agents walking in.
static float3 sky(float2 q, float soft, constant float4 *u, texture2d<float> gate) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float shut = u[1].x;
    float3 c = mix(float3(.050, .034, .092), float3(.012, .008, .026), smoothstep(0.0, 150.0, q.y));
    float m = 1 - smoothstep(211 - soft, 211 + soft, length(q - float2(0, 172)));
    float dark = 1 - smoothstep(211 - soft, 211 + soft, length(q - float2(mix(-439.0, -38.0, shut), 172)));
    c = mix(c, mix(float3(.776, .686, .984), float3(.941, .914, 1), clamp((q.y + 39) / 422, 0.0, 1.0)), m * (1 - dark));
    float2 uv = float2((q.x + 219) / 438, (358 - q.y) / 370);
    float t = all(uv > 0) && all(uv < 1) ? gate.sample(s, uv, level(log2(max(soft * 1.6, 1.0)))).a : 0;
    c = mix(c, float3(.30, .10, .72), t);
    float b = (1 - smoothstep(204 - soft, 206 + soft, abs(q.x))) * (1 - smoothstep(9.0, 13 + soft, abs(q.y - 87)));
    c = mix(c, float3(3.4, 2.5, .55), b * u[1].y);
    for (int i = 0; i < 6; i++) {
        float4 k = u[17 + i];
        c = mix(c, u[23 + i].rgb * float3(3, 3.4, 1.9), (1 - smoothstep(k.z - soft * .6, k.z + soft * .6, length(q - k.xy))) * k.w);
    }
    return c;
}

fragment float4 water(Pixel in [[stage_in]], constant float4 *u [[buffer(0)]], texture2d<float> gate [[texture(0)]]) {
    float2 size = u[0].xy; float t = u[0].w, shut = u[1].x, picked = u[1].z; int hover = int(u[1].w);
    float2 p = float2(in.at.x / u[0].z - size.x * .5, in.at.y / u[0].z);
    float d = max(p.y, .7);
    float2 w = float2(H * p.x / d, -H * F / d);
    float foot = H * F / (d * d) * .75;
    float2 s = wave(w, float2(.25, 1), 5.2, .0135, foot, t) + wave(w, float2(-.5, 1), 3.1, .0068, foot, t) + wave(w, float2(.75, 1), 1.9, .0034, foot, t)
        + wave(w, float2(-.95, .8), 1.15, .0017, foot, t) + wave(w, float2(.35, 1), .67, .0009, foot, t) + wave(w, float2(-.2, 1), .41, .00045, foot, t);
    float lift = 0;
    for (int i = 0; i < 8; i++) {
        float4 r = u[9 + i]; float age = t - r.z;
        if (r.w <= 0 || age < 0 || age > 5) continue;
        float2 v = w - r.xy; float R = length(v) + 1e-3, c = 2.4 * age, z = (R - c) / (.45 + .22 * age);
        float env = exp(-z * z) * exp(-age * .75) * smoothstep(0.0, .15, age), keep = smoothstep(1.2, 4.0, 1.5 / foot), cr = cos(4.2 * (R - c));
        s += r.w * keep * env * cr * v / R; lift += r.w * env * keep * max(cr, 0.0);
    }
    float3 ray = normalize(float3(p.x, -d, -F)), n = normalize(float3(-s.x, 1, -s.y)), r = reflect(ray, n);
    float2 q = float2(r.x, abs(r.y)) / max(-r.z, .1) * F;
    float soft = 2.5 + 34 * smoothstep(.35, 5.0, foot), fr = fresnel(clamp(dot(-ray, n), 0.0, 1.0));
    float3 col = float3(.010, .007, .020) + sky(q, soft, u, gate) * fr * float3(.36, .25, .66) * (1 - .55 * shut);

    float y = 8, dim = mix(1.0, .30, shut), dx = s.x * 150, dy = clamp(s.y * (26 + d * .16), -7.0, 7.0);
    for (int i = 0; i < 12; i++) {
        float f = i, hit = 13 + f * 1.6, cy = y + hit * .5; y += hit;
        float hw = u[3 + i / 4][i % 4] * .5, share = u[6 + i / 4][i % 4], hh = (3 + f * .55) * .5, ax = abs(p.x + dx), ay = abs(p.y - cy - dy * (.35 + f * .07));
        hh *= sqrt(max(0.0, 1 - pow(min(ax / hw, 1.0), 7.0)));
        float a = (1 - smoothstep(hw - 3, hw, ax)) * (1 - smoothstep(hh - .45, hh + .8 + f * .04, ay));
        float glow = (1 - smoothstep(hw * .7, hw + 26, ax)) * exp(-ay / (4 + f * .7)) * .16;
        float3 tint = mix(float3(.90, .84, 1), float3(.36, .21, .74), pow(f / 11, .85));
        float mine = share > .001 ? (1 - smoothstep(hw * share * .7, hw * share * 1.3, ax)) * picked : 0;
        tint = mix(tint * mix(float3(1), float3(.33, .25, .52), picked), u[2].rgb * mix(1.12, .72, f / 11), mine);
        float bright = (hover < 0 ? 1 : hover == i ? 1.15 : .45) * dim, shine = .86 + .5 * clamp(s.y * 9, -.4, .6);
        col = mix(col, tint * shine * bright, a * .96) + tint * glow * bright;
    }
    col += float3(.42, .34, .72) * lift * 2.6 * (1 - .6 * shut);
    col += float3(.16, .11, .28) * exp(-d * .32) * (1 - .6 * shut) * (1 - smoothstep(200.0, 350.0, abs(p.x)));
    col = mix(float3(.0196, .0157, .0275), col, smoothstep(360.0, 265.0, abs(p.x)) * smoothstep(290.0, 262.0, p.y));
    return float4(col + (hash(in.at.xy) + hash(in.at.xy + 91) - 1) / 255, 1);
}
