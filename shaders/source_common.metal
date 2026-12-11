// What the renderer hands to every shader file in this folder and what it expects back.
// Ports of Valve's own headers live in the common_*.metal files. Rules: PORTING.md.
#include <metal_stdlib>
using namespace metal;

// One vertex, read through the Direct3D vertex declaration. An element the mesh lacks reads
// (0, 0, 0, 1), and so do the missing components of a shorter element, as in OpenGL.
struct SourceVertex {
    float4 position;     // POSITION
    float4 positionFlex; // POSITION1
    float4 blendWeight;  // BLENDWEIGHT
    float4 blendIndices; // BLENDINDICES
    float4 normal;       // NORMAL
    float4 normalFlex;   // NORMAL1
    float4 texcoord[8];  // TEXCOORD0 to TEXCOORD7
    float4 tangent;      // TANGENT
    float4 binormal;     // BINORMAL
    float4 color;        // COLOR0
    float4 specular;     // COLOR1
};

// The Direct3D registers exactly as the game set them, plus the fixed-function state a shader
// has to apply itself.
struct SourceConstants {
    float4 vc[256];     // vertex shader float registers c0 to c255
    float4 pc[32];      // pixel shader float registers c0 to c31
    int4 vi[16];        // vertex shader integer registers i0 to i15
    float4 screen;      // 1/width, 1/height, width, height of the render target
    float4 clipPlane;   // Direct3D user clip plane 0, in clip space; the vertex entry point reads it
    uint vb;            // vertex shader bool registers; bit n is bn
    uint pb;            // pixel shader bool registers; bit n is bn
    uint alphaFunc;     // 0: alpha test off; otherwise Direct3D's compare function (D3DCMP_*)
    float alphaRef;
};

// A Direct3D matrix register block holds one column per register, so HLSL's mul(v, M) is one dot
// product per register: mul(v, float4x4 at cN) is mul4x4(v, c.vc + N).
static inline float4 mul4x4(float4 v, constant float4 *m) {
    return float4(dot(v, m[0]), dot(v, m[1]), dot(v, m[2]), dot(v, m[3]));
}
static inline float3 mul4x3(float4 v, constant float4 *m) {
    return float3(dot(v, m[0]), dot(v, m[1]), dot(v, m[2]));
}
static inline float3 mul3x3(float3 v, constant float4 *m) {
    return float3(dot(v, m[0].xyz), dot(v, m[1].xyz), dot(v, m[2].xyz));
}

// Sampler stages. A pixel file lists the stages it uses in its PS_SAMPLERS struct:
//     struct PS_SAMPLERS {
//         SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
//         SOURCE_SAMPLER_CUBE(EnvmapSampler, 1);
//     };
// and passes one on with SAMPLER_2D(s, BaseTextureSampler), which the tex* functions below take.
#define SOURCE_SAMPLER_2D(name, stage) texture2d<float> name [[texture(stage)]]; sampler name##_state [[sampler(stage)]]
#define SOURCE_SAMPLER_CUBE(name, stage) texturecube<float> name [[texture(stage)]]; sampler name##_state [[sampler(stage)]]
#define SOURCE_SAMPLER_3D(name, stage) texture3d<float> name [[texture(stage)]]; sampler name##_state [[sampler(stage)]]
struct Sampler2D {
    texture2d<float> t;
    sampler s;
};
struct SamplerCube {
    texturecube<float> t;
    sampler s;
};
struct Sampler3D {
    texture3d<float> t;
    sampler s;
};
#define SAMPLER_2D(samplers, name) Sampler2D{(samplers).name, (samplers).name##_state}
#define SAMPLER_CUBE(samplers, name) SamplerCube{(samplers).name, (samplers).name##_state}
#define SAMPLER_3D(samplers, name) Sampler3D{(samplers).name, (samplers).name##_state}
static inline float4 tex2D(Sampler2D x, float2 uv) { return x.t.sample(x.s, uv); }
static inline float4 tex2Dbias(Sampler2D x, float4 uvw) { return x.t.sample(x.s, uvw.xy, bias(uvw.w)); }
static inline float4 tex2Dlod(Sampler2D x, float4 uvw) { return x.t.sample(x.s, uvw.xy, level(uvw.w)); }
static inline float4 tex2Dproj(Sampler2D x, float4 uvw) { return x.t.sample(x.s, uvw.xy / uvw.w); }
static inline float4 tex2Dgrad(Sampler2D x, float2 uv, float2 ddx, float2 ddy) {
    return x.t.sample(x.s, uv, gradient2d(ddx, ddy));
}
static inline float4 texCUBE(SamplerCube x, float3 direction) { return x.t.sample(x.s, direction); }
static inline float4 texCUBEbias(SamplerCube x, float4 direction) {
    return x.t.sample(x.s, direction.xyz, bias(direction.w));
}
static inline float4 texCUBElod(SamplerCube x, float4 direction) {
    return x.t.sample(x.s, direction.xyz, level(direction.w));
}
static inline float4 tex3D(Sampler3D x, float3 uvw) { return x.t.sample(x.s, uvw); }
// Direct3D 9 has no 1D textures: the stage is 2D and ToGL samples it with the coordinate register's
// .xy. Guess: fxc copies the scalar into .y; it makes no difference for a texture one texel tall.
static inline float4 tex1D(Sampler2D x, float u) { return x.t.sample(x.s, float2(u, u)); }

// HLSL built-ins whose MSL namesakes are narrower. lerp(x, y, s) is x + s * (y - x) for any s; MSL's
// mix is only defined for s in 0..1. HLSL smoothstep works with reversed or equal edges, which
// Valve's code passes on purpose; MSL's is undefined there, so ports call hlsl_smoothstep.
static inline float lerp(float x, float y, float s) { return x + s * (y - x); }
static inline float2 lerp(float2 x, float2 y, float s) { return x + s * (y - x); }
static inline float3 lerp(float3 x, float3 y, float s) { return x + s * (y - x); }
static inline float4 lerp(float4 x, float4 y, float s) { return x + s * (y - x); }
static inline float2 lerp(float2 x, float2 y, float2 s) { return x + s * (y - x); }
static inline float3 lerp(float3 x, float3 y, float3 s) { return x + s * (y - x); }
static inline float4 lerp(float4 x, float4 y, float4 s) { return x + s * (y - x); }
static inline float hlsl_smoothstep(float a, float b, float x) {
    const float t = saturate((x - a) / (b - a));
    return t * t * (3.0f - 2.0f * t);
}
static inline float2 hlsl_smoothstep(float2 a, float2 b, float2 x) {
    const float2 t = saturate((x - a) / (b - a));
    return t * t * (3.0f - 2.0f * t);
}
static inline float3 hlsl_smoothstep(float3 a, float3 b, float3 x) {
    const float3 t = saturate((x - a) / (b - a));
    return t * t * (3.0f - 2.0f * t);
}
static inline float4 hlsl_smoothstep(float4 a, float4 b, float4 x) {
    const float4 t = saturate((x - a) / (b - a));
    return t * t * (3.0f - 2.0f * t);
}

// ToGL's last vertex step is Direct3D's half-pixel offset. OpenGL also flips y and widens z there;
// this renderer's target needs neither. The entry point calls this on VS_OUTPUT.projPos.
static inline float4 sourceClip(float4 p, constant SourceConstants &c) {
    p.xy += float2(c.screen.x, -c.screen.y) * p.w;
    return p;
}

// The fixed-function end of a pixel shader: the alpha test. The entry point calls this with what
// pixelMain returns.
//
// The loader sets SOURCE_ALPHA_TEST only for draws that have an alpha test on, so only those
// programs can discard. A pixel function that can discard is shaded in the GPU's late-depth mode,
// and that mode picks texture detail along triangle edges differently from the shaders OpenGL
// runs: on a fixed view of de_train 2,350 pixels differed from OpenGL with the test in every
// program, and 91 with this split.
struct SourcePixelOut {
    float4 color [[color(0)]];
};

// sRGB writing in the shader. Direct3D switches sRGB writing per draw; in Metal it is the format of the target's view,
// fixed for a render pass, and a switch meant ending the pass and loading the 4K targets again (decals and the HUD on
// de_dust2, 2026-12-10). A draw whose setting differs from its pass's view converts here instead; the device links
// such a draw's pipeline with these function constants (mtlbackend.mm, DrawIndexed). Undefined for every other draw.
//   sourceSrgb 1: the view writes bytes as they are and the draw wants sRGB: encode, as an sRGB view would.
//   sourceSrgb 2: the view is sRGB and the draw wants bytes as they are: decode, and the view encodes them back.
//   sourceBlend: the draw blends. The pipeline's blending is off, and the shader blends with the target's pixel
//     (Apple GPUs read it from tile memory), in the draw's own encoding: decoded for a draw with sRGB writing, as the
//     bytes for one without. The factors and the operation are Metal's MTLBlendFactor and MTLBlendOperation numbers,
//     for color and alpha alike.
constant uint sourceSrgbIn [[function_constant(0)]];
constant bool sourceBlendIn [[function_constant(1)]];
constant uint sourceBlendSourceIn [[function_constant(2)]];
constant uint sourceBlendDestinationIn [[function_constant(3)]];
constant uint sourceBlendOperationIn [[function_constant(4)]];
constant uint sourceSrgb = is_function_constant_defined(sourceSrgbIn) ? sourceSrgbIn : 0;
constant bool sourceBlend = is_function_constant_defined(sourceBlendIn) && sourceBlendIn;
constant uint sourceBlendSource = is_function_constant_defined(sourceBlendSourceIn) ? sourceBlendSourceIn : 1;
constant uint sourceBlendDestination = is_function_constant_defined(sourceBlendDestinationIn) ? sourceBlendDestinationIn : 0;
constant uint sourceBlendOperation = is_function_constant_defined(sourceBlendOperationIn) ? sourceBlendOperationIn : 0;

// Interpolate each nonlinear segment at eight Chebyshev nodes over [t_min, 1], then use
// Horner evaluation around the midpoint. t_min is t at the segment's sRGB threshold.
// Encode uses t = x^(1/4) and f(t) = 1.055*t^(5/3) - 0.055. Decode uses
// t = sqrt((x + 0.055)/1.055) and f(t) = t^(24/5). Keep the linear segments exact.
// On M1 Max the largest difference from precise::powr was 6e-7 over 1,048,576 inputs.
static inline float3 sourceSrgbEncode(float3 x) {
    x = saturate(x);
    const float3 z = sqrt(sqrt(x)) - 0.6182725160f;
    float3 v = -0.0679922621f;
    v = fma(v, z, 0.0646821453f);
    v = fma(v, z, -0.0480329113f);
    v = fma(v, z, 0.0647174908f);
    v = fma(v, z, -0.1237105631f);
    v = fma(v, z, 0.6880558246f);
    v = fma(v, z, 1.2761095082f);
    v = fma(v, z, 0.4183896754f);
    return select(v, 12.92f * x, x <= 0.0031308f);
}
static inline float3 sourceSrgbDecode(float3 x) {
    x = saturate(x);
    const float3 z = sqrt((x + 0.055f) / 1.055f) - 0.6503944261f;
    float3 v = 0.0095771792f;
    v = fma(v, z, -0.0352249205f);
    v = fma(v, z, 0.6678831538f);
    v = fma(v, z, 2.7151757674f);
    v = fma(v, z, 3.9241896954f);
    v = fma(v, z, 2.7345735305f);
    v = fma(v, z, 0.9360803229f);
    v = fma(v, z, 0.1268378046f);
    return select(v, x / 12.92f, x <= 0.04045f);
}
static inline float4 sourceBlendFactor(uint f, float4 s, float4 d) {
    switch (f) {
    case 0: return float4(0);
    case 1: return float4(1);
    case 2: return s;
    case 3: return 1 - s;
    case 4: return float4(s.a);
    case 5: return float4(1 - s.a);
    case 6: return d;
    case 7: return 1 - d;
    case 8: return float4(d.a);
    case 9: return float4(1 - d.a);
    case 10: return float4(float3(min(s.a, 1 - d.a)), 1);
    }
    return float4(1);
}
// color: what the pixel shader returned; target: the pixel in the target, as the pass's view reads it.
static inline float4 sourceSrgbWrite(float4 color, float4 target) {
    if (sourceBlend) {
        // the hardware clamps a fixed-point target's inputs and result to 0..1
        const float4 s = saturate(color);
        float4 d = target;
        if (sourceSrgb == 1)
            d.rgb = sourceSrgbDecode(d.rgb);
        else if (sourceSrgb == 2)
            d.rgb = sourceSrgbEncode(d.rgb);
        const float4 a = s * sourceBlendFactor(sourceBlendSource, s, d);
        const float4 b = d * sourceBlendFactor(sourceBlendDestination, s, d);
        switch (sourceBlendOperation) {
        case 1: color = a - b; break;
        case 2: color = b - a; break;
        case 3: color = min(s, d); break;
        case 4: color = max(s, d); break;
        default: color = a + b; break;
        }
        color = saturate(color);
    }
    if (sourceSrgb == 1)
        color.rgb = sourceSrgbEncode(color.rgb);
    else if (sourceSrgb == 2)
        color.rgb = sourceSrgbDecode(color.rgb);
    return color;
}

static inline SourcePixelOut sourceOutput(float4 color, float4 fragCoord, constant SourceConstants &c) {
#if SOURCE_ALPHA_TEST
    if (c.alphaFunc) {
        const float a = saturate(color.a), r = c.alphaRef;
        bool pass = true;
        switch (c.alphaFunc) {
        case 1: pass = false; break;
        case 2: pass = a < r; break;
        case 3: pass = a == r; break;
        case 4: pass = a <= r; break;
        case 5: pass = a > r; break;
        case 6: pass = a != r; break;
        case 7: pass = a >= r; break;
        }
        if (!pass)
            discard_fragment();
    }
#endif
    return {color};
}
