#include <metal_stdlib>
using namespace metal;

// Laid out like Vertex, FrameUniforms and SkyUniforms in Swift.
struct Vertex {
    float3 position;
    float3 normal;
    float2 uv;
    uchar4 color;               // a is 0 for what glows by itself; 1 and 254 are the same for pictures without holes
};

struct Frame {
    float4x4 viewProjection;    // everything is placed relative to the eye
    float4x4 clipToWorld;       // directions only, seen from the eye
    float4 forward;
    float4 sun;                 // towards the light
    float4 look;                // x: each colour to this power, the brightness of the Escape pad's Graphic Detail
    float4 lightRamp[32];
};

struct Placed {
    float4x4 transform;        // to a place relative to the eye
    float4 anchor;             // where the model's own zero lies; takes large numbers out before they cost precision
    float strength;             // of the light, for this object
    float plain;                // 1: one colour, the average of the picture (ground without Terrain Textures)
};

struct SceneFragment {
    float4 position [[position]];
    float3 normal;
    float2 uv;
    float4 color;
    float depth;
    float strength [[flat]];
    float plain [[flat]];
};

vertex SceneFragment sceneVertex(uint id [[vertex_id]],
                                 const device Vertex *vertices [[buffer(0)]],
                                 constant Frame &frame [[buffer(1)]],
                                 constant Placed &placed [[buffer(2)]]) {
    const device Vertex &v = vertices[id];
    float4 world = placed.transform * float4(v.position - placed.anchor.xyz, 1);
    SceneFragment out;
    out.position = frame.viewProjection * world;
    out.normal = (placed.transform * float4(v.normal, 0)).xyz;
    out.strength = placed.strength;
    out.plain = placed.plain;
    out.uv = v.uv;
    out.color = float4(v.color) / 255;
    out.depth = dot(world.xyz, frame.forward.xyz);
    return out;
}

// The original's light: the angle to the sun, dimmed to three quarters near the viewer and rising to full at 600 m,
// then looked up in the mission's light table.
static float3 lit(float3 color, float3 normal, float depth, float strength, constant Frame &frame) {
    float distance = clamp(0.7496 + 0.000417 * depth, 0.75, 1.0);
    float light = saturate(dot(normalize(normal), frame.sun.xyz)) * strength * distance;
    float level = light * 31;
    uint low = uint(level);
    return color * mix(frame.lightRamp[low].rgb, frame.lightRamp[min(low + 1, 31u)].rgb, fract(level));
}

fragment float4 sceneFragment(SceneFragment in [[stage_in]],
                              constant Frame &frame [[buffer(1)]],
                              texture2d<float> picture [[texture(0)]],
                              sampler pictureSampler [[sampler(0)]]) {
    // The smallest of the pictures the GPU made is one pixel, their average.
    float4 texel = in.plain > 0.5 ? picture.sample(pictureSampler, in.uv, level(16)) : picture.sample(pictureSampler, in.uv);
    bool isSolid = in.color.a > 0.5 / 255 && in.color.a < 254.5 / 255;
    if (texel.a < 0.5 && !isSolid) { discard_fragment(); }
    // Holes are stored black; dividing by the coverage keeps their dark edge out of the picture.
    float3 color = texel.rgb / (isSolid ? 1 : texel.a) * in.color.rgb;
    return float4(pow(in.color.a < 0.5 ? color : lit(color, in.normal, in.depth, in.strength, frame), frame.look.x), 1);
}

// The rear mirror: its glass shows the world behind, the wrong way round.
fragment float4 mirrorFragment(SceneFragment in [[stage_in]],
                               constant Frame &frame [[buffer(1)]],
                               texture2d<float> picture [[texture(0)]],
                               texture2d<float> glass [[texture(1)]],
                               texture2d<float> reflection [[texture(2)]],
                               sampler pictureSampler [[sampler(0)]],
                               sampler reflectionSampler [[sampler(1)]]) {
    float4 edge = picture.sample(pictureSampler, in.uv);
    float clear = glass.sample(pictureSampler, in.uv).a;
    if (edge.a + clear < 0.5) { discard_fragment(); }
    float3 behind = reflection.sample(reflectionSampler, 1 - in.uv).rgb;
    return float4(pow((edge.rgb + behind * clear) / (edge.a + clear), frame.look.x), 1);
}

// A picture that faces the viewer: smoke or an explosion.
struct SpriteCorners {
    float4 places[4];           // relative to the eye: bottom left, bottom right, top left, top right
    float opacity;
    float light;                // position in the light table, negative for things that glow
};

struct SpriteFragment {
    float4 position [[position]];
    float2 uv;
    float3 light [[flat]];
    float opacity [[flat]];
};

vertex SpriteFragment spriteVertex(uint id [[vertex_id]],
                                   constant Frame &frame [[buffer(1)]],
                                   constant SpriteCorners &sprite [[buffer(2)]]) {
    SpriteFragment out;
    out.position = frame.viewProjection * float4(sprite.places[id].xyz, 1);
    out.uv = float2(id & 1, id >> 1);  // the first row of these pictures is the bottom
    out.light = sprite.light < 0 ? float3(1) : frame.lightRamp[uint(saturate(sprite.light) * 31)].rgb;
    out.opacity = sprite.opacity;
    return out;
}

fragment float4 spriteFragment(SpriteFragment in [[stage_in]],
                               constant Frame &frame [[buffer(1)]],
                               texture2d<float> picture [[texture(0)]],
                               sampler pictureSampler [[sampler(1)]]) {
    // Holes are black, so the colour is multiplied with the coverage already; the brightness goes to the colour itself.
    float4 texel = picture.sample(pictureSampler, in.uv);
    float3 color = pow(texel.rgb * in.light / max(texel.a, 1e-4), frame.look.x) * texel.a;
    return float4(color, texel.a) * in.opacity;
}

struct SkyFragment {
    float4 position [[position]];
    float3 direction;
};

vertex SkyFragment skyVertex(uint id [[vertex_id]], constant Frame &frame [[buffer(1)]]) {
    float2 corner = float2((id << 1) & 2, id & 2) * 2 - 1;
    SkyFragment out;
    out.position = float4(corner, 0, 1);  // depth 0 is infinitely far away
    out.direction = (frame.clipToWorld * float4(corner, 0, 1)).xyz;
    return out;
}

struct Sky {
    uint horizonPictures;       // 0 also without Horizon Textures
    uint isPlain;               // without Clouds the sky is one colour
    float4 plain;
};

// The original's sky: a sphere of 6000 m whose centre lies 5400 m below the viewer, with one cloud picture every 1500 m.
// In front of it stands a ring of horizon pictures, 6000 m away and 1170 m high.
fragment float4 skyFragment(SkyFragment in [[stage_in]],
                            constant Frame &frame [[buffer(1)]],
                            constant Sky &sky [[buffer(2)]],
                            texture2d<float> clouds [[texture(0)]],
                            texture2d_array<float> horizon [[texture(1)]],
                            sampler cloudSampler [[sampler(0)]],
                            sampler horizonSampler [[sampler(1)]]) {
    const float radius = 6000, depth = 5400, ringHeight = 1170.0 / 6000.0;
    float3 d = normalize(in.direction);
    float reach = sqrt(depth * depth * d.y * d.y + radius * radius - depth * depth) - depth * d.y;
    float3 color = sky.isPlain ? sky.plain.rgb : clouds.sample(cloudSampler, d.xz * reach / 1500 + 2).rgb;
    float rise = d.y / max(length(d.xz), 1e-5) / ringHeight;
    if (sky.horizonPictures > 0 && rise < 1) {
        // Picture 0 starts at north and they follow clockwise. Their first row is the bottom.
        float turn = (atan2(d.x, d.z) / (2 * M_PI_F) + 1) * sky.horizonPictures;
        float4 strip = horizon.sample(horizonSampler, float2(fract(turn), saturate(rise)), uint(turn) % sky.horizonPictures,
                                      level(clamp(-rise * 60, 0.0, 5.0)));  // below the ring its lowest row runs together
        color = mix(color, strip.rgb / max(strip.a, 0.01), strip.a);
    }
    return float4(pow(color, frame.look.x), 1);
}

// The shell's screens between missions: one picture of 640 x 480, as large as the window allows with its sides kept.
struct ShellFragment {
    float4 position [[position]];
    float2 uv;
};

vertex ShellFragment shellVertex(uint id [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
    float2 corner = float2(id & 1, id >> 1);
    ShellFragment out;
    out.position = float4((corner.x * 2 - 1) * scale.x, (1 - corner.y * 2) * scale.y, 0, 1);
    out.uv = corner;
    return out;
}

fragment float4 shellFragment(ShellFragment in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    return float4(picture.sample(smooth, in.uv).rgb, 1);
}
