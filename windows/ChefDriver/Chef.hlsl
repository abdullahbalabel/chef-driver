// Chef's fur and face. The same maths as Chef3D.swift, whose shaders run in SceneKit.
cbuffer Scene : register(b0)
{
    row_major float4x4 view;
    float4 middle, tips, middleTwist, tipTwist; // where the hairs are, against where they rest
    float4 fur;                                 // hue (0 to 1), clock, ruffle
};
cbuffer Part : register(b1)
{
    row_major float4x4 world;
    float4 colour;   // linear; w is 1 for a glossy part
    float4 layers;   // first shell, number of shells
};
Texture2DArray hairs : register(t0);
SamplerState tiled : register(s0);

static const float3 eye = float3(0, 0, 6.4);

float3 toLinear(float3 c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
float3 fromHue(float h, float s, float v) { return toLinear(v * lerp(1, saturate(abs(frac(h + float3(1, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1), s)); }

float3 lit(float3 n, float3 at, float glossy, out float3 shine)
{
    static const float3 towards[2] = { float3(0.55, -0.9, -0.95), float3(-1, 0.5, 0.1) };
    static const float3 colours[2] = { float3(0.95, 0.92, 0.86), float3(0.19, 0.28, 0.38) };
    float3 sum = toLinear(float3(0.45, 0.47, 0.5));
    shine = 0;
    for (int i = 0; i < 2; i++)
    {
        float3 l = -normalize(towards[i]);
        float facing = saturate(dot(n, l));
        sum += toLinear(colours[i]) * facing;
        if (glossy > 0 && facing > 0) shine += toLinear(colours[i]) * pow(saturate(dot(n, normalize(l + normalize(eye - at)))), 90);
    }
    return sum;
}

struct Hair { float3 root : POSITION; float3 normal : NORMAL; float length : LENGTH; float2 place : TEXCOORD; };
struct Strand { float4 at : SV_Position; float3 normal : NORMAL; float3 seen : POSITION; float3 place : TEXCOORD; nointerpolation float height : HEIGHT; };

Strand growHair(Hair v, uint shell : SV_InstanceID)
{
    static const float furLength = 0.42, shells = 36;
    float number = layers.x + shell, h = number / shells;
    float3 r = v.root;
    float3 wave = float3(sin(r.y * 5 + r.z * 3), 0.6 * sin(r.x * 5 - r.z * 4), sin(r.x * 4 + r.y * 4));
    float3 p = r + v.normal * (furLength * v.length * h) + float3(0.05, -0.42, 0.05) * (furLength * v.length * h * h) + wave * (0.022 * v.length * h * h);
    if (h > 0)
    {
        // The fur swings by its length: short hair around the face hardly moves. Where it would be pushed into the
        // body it lies down along the skin instead, so the skin never shows.
        float close = h * (1 - 0.45 * h), far = h * h * 0.75, ripple = (0.006 + 0.05 * fur.z) * h * h;
        float around = saturate((length(float2((p.x + 0.08) / 1.2, (p.y - 0.22) / 1.05)) - 0.36) / 0.36);
        float longHair = 0.16 + 0.84 * lerp(1, around * around * (3 - 2 * around), smoothstep(0.0, 0.2, p.z));
        float3 swing = (middle.xyz * close + tips.xyz * far + cross(middleTwist.xyz * close + tipTwist.xyz * far, p)) * longHair;
        swing -= v.normal * min(dot(swing, v.normal), 0) * 0.85;
        float a = fur.y * 7 - p.x * 4.5 + p.y * 3, b = fur.y * 5.3 + p.y * 5 + p.z * 4;
        p += swing + ripple * longHair * float3(sin(a) + 0.5 * sin(b * 1.7), 0.7 * sin(b), 0.8 * sin(a * 0.8 + b));
    }
    Strand o;
    float4 at = mul(float4(p, 1), world);
    o.at = mul(at, view);
    o.seen = at.xyz;
    o.normal = mul(v.normal, (float3x3)world);
    o.place = float3(v.place, max(number - 1, 0));
    o.height = h;
    return o;
}

float4 skin(Strand v) : SV_Target
{
    float3 shine;
    return float4(fromHue(fur.x, 0.9, 0.68) * lit(normalize(v.normal), v.seen, 0, shine), 1);
}

float4 strand(Strand v, bool solid)
{
    float2 c = hairs.Sample(tiled, v.place).rg; // brightness times cover, cover
    if (solid ? c.g < 0.4 : c.g <= 0.002) discard;
    float3 shine, tint = 0.74 * fromHue(fur.x, 0.88 - 0.22 * v.height, 1) * lit(normalize(v.normal), v.seen, 0, shine);
    return solid ? float4(tint * c.r / c.g, 1) : float4(tint * c.r, c.g);
}
float4 solidHair(Strand v) : SV_Target { return strand(v, true); }
float4 softHair(Strand v) : SV_Target { return strand(v, false); }

struct Point { float3 at : POSITION; float3 normal : NORMAL; };
struct Surface { float4 at : SV_Position; float3 normal : NORMAL; float3 seen : POSITION; };

Surface placePart(Point v)
{
    Surface o;
    float4 at = mul(float4(v.at, 1), world);
    o.at = mul(at, view);
    o.seen = at.xyz;
    o.normal = mul(v.normal, (float3x3)world);
    return o;
}

float4 paintPart(Surface v) : SV_Target
{
    float3 shine, light = lit(normalize(v.normal), v.seen, colour.w, shine);
    return float4(colour.rgb * light + shine, 1);
}

// Light adds up in linear values; the screen wants display values.
Texture2D<float4> drawn : register(t0);
float4 corner(uint i : SV_VertexID) : SV_Position { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }
float4 finish(float4 at : SV_Position) : SV_Target
{
    float4 c = drawn.Load(int3(at.xy, 0));
    float3 light = saturate(c.rgb / max(c.a, 0.001));
    float3 shown = light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055;
    return float4(shown * c.a, c.a);
}
