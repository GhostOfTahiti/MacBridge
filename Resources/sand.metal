// A line of glowing sand that drifts by, in one agent's colour. Every agent has its own bends and its own pace.
// u: 0 width, height, scale, time · 1 colour, strength · 2 the agent's own four numbers, each from 0 to 1
#include <metal_stdlib>
using namespace metal;

struct Pixel { float4 at [[position]]; };
vertex Pixel sheet(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }

static float hash(float2 p) {
    uint2 q = uint2(int2(floor(p))); uint v = q.x + (q.y * 747796405u + 2891336453u);
    v = ((v >> ((v >> 28u) + 4u)) ^ v) * 277803737u; return float((v >> 22u) ^ v) / 4294967295.0;
}
static float soft(float2 p) {
    float2 i = floor(p), f = p - i; f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}
static float cloud(float2 p) { return soft(p) * .55 + soft(p * 2.1 + 7) * .3 + soft(p * 4.3 + 19) * .15; }

// A head that lights up quickly and leaves a long tail: 1 just behind the front, 0 at both ends, so there's never a seam.
static float comet(float x, float tail) { float f = fract(x); return pow(f, tail) * smoothstep(1.0, .86, f); }

// How far down the line runs at x.
static float bend(float x, float t, float4 me) {
    return .5 + .17 * sin(x * (1.5 + me.x) + t * .21 + me.y * 6.28) + .10 * sin(x * (3.1 + me.z * 1.3) - t * .34 + me.w * 6.28) + .035 * sin(x * 7.3 + t * .55 + me.x * 6.28);
}

fragment float4 sand(Pixel in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float2 size = u[0].xy, px = in.at.xy / u[0].z; float t = u[0].w; float4 me = u[2]; float3 tint = pow(u[1].rgb, float3(1.7)) * 1.25;      // deeper than on the ring, because light piles up here
    float x = px.x / size.y, pace = .16 + .07 * me.z;                  // x counts in heights, so the bends look the same in any width
    float line = bend(x, t, me) * size.y, slope = (bend(x + .02, t, me) - bend(x - .02, t, me)) / .04;
    float across = (px.y - line) / sqrt(1 + slope * slope);            // distance to the line, in points
    // Bright heads run along the line and thin out behind them.
    float run = x * .42 - t * pace, first = comet(run + me.w, 2.2), second = comet(run * .63 + me.x + .37, 3.0) * .85;
    float head = .30 + 1.05 * max(first, second);
    float wide = size.y * (.045 + .05 * cloud(float2(x * 2.2 - t * .3, me.y * 40))) * (.7 + .8 * head);

    float3 col = 0; float a = 0;
    // The glow, and the dust that hangs around it.
    float glow = exp(-abs(across) / (wide * 1.7)) * .34 * head, dust = cloud(float2(x * 3.1 - t * .34, px.y / size.y * 4.2 + me.x * 30)) * exp(-pow(across / (size.y * .26), 2)) * .20;
    col += tint * (glow + dust); a += glow + dust;
    // The grains: three layers that move at their own speed, thick in the middle and scattered at the edge.
    for (int i = 0; i < 3; i++) {
        float f = i, g = 1.15 + f * .55; float2 cell = float2(px.x + t * -(26 + 17 * f) * (1 + me.z * .4), px.y - (line - size.y * .5) + 4 * sin(px.x * .02 + t * .6 + f * 2)) / g;
        float grain = hash(cell + f * 131), thick = exp(-pow(across / (wide * (.75 + .75 * f)), 2)), there = smoothstep(1 - .52 * thick * (.35 + .65 * head) / (1 + f * .5), 1.0, grain);
        float blink = .72 + .28 * sin(t * (2 + 3 * hash(cell + 9)) + grain * 60), light = there * thick * blink * (1.5 - .28 * f) * smoothstep(.62, .22, length(fract(cell) - .5));
        col += mix(tint, float3(1), .30 * thick * thick * head * there) * light; a += light;
    }
    float core = exp(-pow(across / (wide * .26), 2)) * head * .55; col += mix(tint, float3(1), .22) * core; a += core;
    float edge = smoothstep(0.0, size.y * .55, px.x) * smoothstep(0.0, size.y * .55, size.x - px.x) * smoothstep(0.0, size.y * .16, px.y) * smoothstep(0.0, size.y * .16, size.y - px.y);
    col *= edge * u[1].a; a = saturate(a) * edge * u[1].a;
    return float4(min(col, float3(1)), max(a, max(col.r, max(col.g, col.b)) * .9));
}
