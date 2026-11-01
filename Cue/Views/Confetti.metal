#include <metal_stdlib>
using namespace metal;

/// One piece as `Celebration` hands it over: its middle in the screen's layer (points, y downward, z toward the eye),
/// half its picture's sides as turned there, how much the emitter cell darkens it, and its picture in the atlas.
struct ConfettiPiece {
    packed_float3 centre;
    packed_float3 across;
    packed_float3 down;
    float shade;
    float2 picture;
};

/// The screen in points and the perspective of the layer holding the emitters, about its middle.
struct ConfettiScreen {
    float2 size;
    float2 middle;
    float m34;
};

struct ConfettiCorner {
    float4 position [[position]];
    float2 place;
    float shade;
};

/// Each piece is a card of four corners, turned in space and seen in perspective, as Core Animation draws a plane
/// particle; the corner's w carries the perspective so the picture is laid on it the same way.
vertex ConfettiCorner confettiVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                                     const device ConfettiPiece *pieces [[buffer(0)]],
                                     constant ConfettiScreen &screen [[buffer(1)]]) {
    ConfettiPiece piece = pieces[index];
    float2 side = float2(corner & 1 ? 1 : -1, corner & 2 ? 1 : -1);
    float3 point = float3(piece.centre) + side.x * float3(piece.across) + side.y * float3(piece.down);
    float w = 1 + screen.m34 * point.z;
    float2 seen = screen.middle + (point.xy - screen.middle) / w;
    float2 clip = float2(seen.x / screen.size.x * 2 - 1, 1 - seen.y / screen.size.y * 2);
    ConfettiCorner out;
    out.position = float4(clip * w, 0, w);
    // Messages' cells show a third of their atlas each way (`contentsRect` 0.333).
    out.place = piece.picture + (side * 0.5 + 0.5) * 0.333;
    out.shade = piece.shade;
    return out;
}

/// The picture read between its pixels, as the cells' linear filters do; colours are premultiplied.
fragment float4 confettiFragment(ConfettiCorner in [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler between(filter::linear, address::clamp_to_edge);
    return atlas.sample(between, in.place) * in.shade;
}
