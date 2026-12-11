#import <Foundation/Foundation.h>
#include "mtlmodule.h"
#include <cctype>
#include <cstdlib>
#include <set>


namespace {
std::string lower(std::string s) {
    for (char &c : s)
        c = (char)tolower((unsigned char)c);
    return s;
}

bool readFile(const std::string &path, std::string &out) {
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path.c_str()]];
    if (!data)
        return false;
    out.assign((const char *)data.bytes, data.length);
    return true;
}

// Metal compiles one string at run time, so #include "x.metal" is pasted here, each file once.
bool expand(const std::string &folder, const std::string &name, std::set<std::string> &seen, std::string &out,
            std::string &error, int depth) {
    std::string text;
    if (!readFile(folder + "/" + name, text)) {
        error = "cannot read " + name;
        return false;
    }
    if (depth > 8) {
        error = "includes nest too deeply at " + name;
        return false;
    }
    out += "#line 1 \"" + name + "\"\n";
    size_t at = 0;
    int line = 0;
    while (at < text.size()) {
        size_t end = text.find('\n', at);
        if (end == std::string::npos)
            end = text.size();
        std::string row = text.substr(at, end - at);
        at = end + 1;
        ++line;
        size_t p = row.find_first_not_of(" \t");
        if (p != std::string::npos && row.compare(p, 8, "#include") == 0) {
            size_t open = row.find('"', p), close = open == std::string::npos ? open : row.find('"', open + 1);
            if (close != std::string::npos) {
                std::string child = row.substr(open + 1, close - open - 1);
                if (seen.insert(lower(child)).second && !expand(folder, child, seen, out, error, depth + 1))
                    return false;
                out += "#line " + std::to_string(line + 1) + " \"" + name + "\"\n";
                continue;
            }
        }
        out += row;
        out += '\n';
    }
    return true;
}

// The combo lines of the .fxc, filtered the way Valve's fxc_prep.pl filters them for a PC build:
// [XBOX] lines are dropped, and so are lines tagged for another shader model than this label's.
void combos(MetalModuleSource &source, const std::string &text) {
    const size_t under = source.label.rfind('_');
    const std::string model = under == std::string::npos ? "" : source.label.substr(under + 1); // ps20b
    size_t at = 0;
    while (at < text.size()) {
        size_t end = text.find('\n', at);
        if (end == std::string::npos)
            end = text.size();
        std::string row = text.substr(at, end - at);
        at = end + 1;
        size_t p = row.find_first_not_of(" \t");
        if (p == std::string::npos || row.compare(p, 2, "//") != 0)
            continue;
        p = row.find_first_not_of(" \t", p + 2);
        if (p == std::string::npos)
            continue;
        const bool isStatic = row.compare(p, 6, "STATIC") == 0, isDynamic = row.compare(p, 7, "DYNAMIC") == 0;
        if (!isStatic && !isDynamic)
            continue;
        size_t colon = row.find_first_not_of(" \t", p + (isStatic ? 6 : 7));
        if (colon == std::string::npos || row[colon] != ':')
            continue;
        size_t q1 = row.find('"', colon), q2 = q1 == std::string::npos ? q1 : row.find('"', q1 + 1);
        size_t q3 = q2 == std::string::npos ? q2 : row.find('"', q2 + 1);
        size_t q4 = q3 == std::string::npos ? q3 : row.find('"', q3 + 1);
        if (q4 == std::string::npos)
            continue;
        const std::string range = row.substr(q3 + 1, q4 - q3 - 1), tags = lower(row.substr(q4 + 1));
        const size_t dots = range.find("..");
        if (dots == std::string::npos)
            continue;
        if (tags.find("[xbox]") != std::string::npos)
            continue;
        bool tagged = false, mine = false;
        for (size_t t = tags.find('['); t != std::string::npos; t = tags.find('[', t + 1)) {
            const size_t close = tags.find(']', t);
            if (close == std::string::npos)
                break;
            const std::string tag = tags.substr(t + 1, close - t - 1);
            if (tag.size() > 2 && (tag.compare(0, 2, "ps") == 0 || tag.compare(0, 2, "vs") == 0) &&
                isdigit((unsigned char)tag[2]) && tag[0] == lower(model)[0]) {
                tagged = true;
                mine = mine || tag == lower(model);
            }
        }
        if (tagged && !mine)
            continue;
        MetalModuleCombo combo{row.substr(q1 + 1, q2 - q1 - 1), atoi(range.c_str()), atoi(range.c_str() + dots + 2)};
        (isStatic ? source.statics : source.dynamics).push_back(combo);
    }
}

std::string message(NSError *error) {
    return error ? std::string(error.localizedDescription.UTF8String ?: "unknown error") : "unknown error";
}

// Appended to every file. The file supplies vertexMain or pixelMain and the structs named here.
// The vertex entry reads the game's own vertex buffers through the Direct3D vertex declaration:
// one table entry per SourceVertex field names the stream (buffers 2 to 5), the byte offset of the
// field in the first vertex, the stride and the format (mtl::VertexFormat). The device checks that
// offsets and strides are multiples of four. The formats are the ones ToGL accepts in a
// declaration, read the way OpenGL reads ToGL's attribute arrays: a D3DCOLOR is four bytes in
// memory order, normalized.
const char *vertexEntry = R"MSL(
#line 1 "vertex entry"
struct SourceStreamField {
    uint stream, offset, stride, format;
};
struct SourceVertexLayout {
    SourceStreamField field[18];
};
static inline float4 sourceFetch(const device uint *s, uint index, SourceStreamField f) {
    const uint at = (f.offset + index * f.stride) >> 2;
    switch (f.format) {
    case 1: return float4(as_type<float>(s[at]), 0, 0, 1);
    case 2: return float4(as_type<float>(s[at]), as_type<float>(s[at + 1]), 0, 1);
    case 3: return float4(as_type<float>(s[at]), as_type<float>(s[at + 1]), as_type<float>(s[at + 2]), 1);
    case 4: return float4(as_type<float>(s[at]), as_type<float>(s[at + 1]), as_type<float>(s[at + 2]),
                          as_type<float>(s[at + 3]));
    case 5: return float4(as_type<uchar4>(s[at]));
    case 6: return float4(as_type<uchar4>(s[at])) / 255.0f;
    case 7: {
        const short2 v = as_type<short2>(s[at]);
        return float4(float(v.x), float(v.y), 0, 1);
    }
    }
    return float4(0, 0, 0, 1);
}
vertex VS_OUTPUT sourceVertexEntry(uint sourceVertexId [[vertex_id]],
                                   constant SourceConstants &sourceConstants [[buffer(1)]],
                                   const device uint *sourceStream0 [[buffer(2)]],
                                   const device uint *sourceStream1 [[buffer(3)]],
                                   const device uint *sourceStream2 [[buffer(4)]],
                                   const device uint *sourceStream3 [[buffer(5)]],
                                   constant SourceVertexLayout &sourceLayout [[buffer(6)]]) {
#define field(i) sourceFetch(sourceLayout.field[i].stream == 0 ? sourceStream0 \
                               : sourceLayout.field[i].stream == 1 ? sourceStream1 \
                               : sourceLayout.field[i].stream == 2 ? sourceStream2 : sourceStream3, \
                               sourceVertexId, sourceLayout.field[i])
    SourceVertex v;
    v.position = field(0);
    v.positionFlex = field(1);
    v.blendWeight = field(2);
    v.blendIndices = field(3);
    v.normal = field(4);
    v.normalFlex = field(5);
    for (uint t = 0; t < 8; ++t)
        v.texcoord[t] = field(6 + t);
    v.tangent = field(14);
    v.binormal = field(15);
    v.color = field(16);
    v.specular = field(17);
#undef field
    VS_OUTPUT o = vertexMain(v, sourceConstants);
#if SOURCE_CLIP_PLANE
    // ToGL: gl_ClipVertex is the position as the Direct3D shader wrote it, before any fix-up.
    o.sourceClipDistance = dot(o.projPos, sourceConstants.clipPlane);
#endif
    o.projPos = sourceClip(o.projPos, sourceConstants);
    return o;
}
)MSL";
const char *pixelEntry = R"MSL(
#line 1 "pixel entry"
fragment SourcePixelOut sourcePixelEntry(PS_INPUT i [[stage_in]], PS_SAMPLERS s,
                                         constant SourceConstants &sourceConstants [[buffer(0)]],
                                         float4 sourceTarget [[color(0), function_constant(sourceBlend)]]) {
    SourcePixelOut o = sourceOutput(pixelMain(i, s, sourceConstants), i.fragCoord, sourceConstants);
    if (sourceSrgb)
        o.color = sourceSrgbWrite(o.color, sourceBlend ? sourceTarget : float4(0));
    return o;
}
)MSL";
} // namespace

bool MetalModuleLoad(const std::string &folder, const std::string &label, MetalModuleSource &out,
                     std::string &error) {
    out = MetalModuleSource();
    out.label = lower(label);
    error.clear();
    const size_t under = out.label.rfind('_');
    if (under == std::string::npos || under + 1 >= out.label.size() ||
        (out.label[under + 1] != 'v' && out.label[under + 1] != 'p')) {
        error = "label " + label + " does not end in a vertex or pixel shader model";
        return false;
    }
    out.vertex = out.label[under + 1] == 'v';
    const std::string name = out.label + ".metal";
    if (![[NSFileManager defaultManager] fileExistsAtPath:[NSString stringWithUTF8String:(folder + "/" + name).c_str()]])
        return false;
    std::set<std::string> seen{name};
    if (!expand(folder, name, seen, out.text, error, 0))
        return false;
    if (out.vertex) {
        // Room for a clip distance next to the position in VS_OUTPUT. The macro is empty unless the
        // draw has a user clip plane (MetalModuleCompile sets SOURCE_CLIP_PLANE). It is defined in
        // the text, ahead of the first #line, because a macro handed to the compiler cannot hold
        // spaces.
        const size_t position = out.text.find("[[position]]");
        const size_t end = position == std::string::npos ? position : out.text.find(';', position);
        if (end == std::string::npos || out.text.find("[[position]]", end) != std::string::npos) {
            error = "expected one [[position]] member, VS_OUTPUT's projPos";
            return false;
        }
        out.text.insert(end + 1, " SOURCE_CLIP_MEMBER");
        out.text.insert(0, "#if SOURCE_CLIP_PLANE\n"
                           "#define SOURCE_CLIP_MEMBER float sourceClipDistance [[clip_distance]];\n"
                           "#else\n#define SOURCE_CLIP_MEMBER\n#endif\n");
    }
    // Combo lines count only in the program's own file, as in the .fxc.
    std::string own;
    readFile(folder + "/" + name, own);
    combos(out, own);
    return true;
}

bool MetalModuleDecode(const MetalModuleSource &source, int staticIndex, int dynamicIndex,
                       std::vector<std::pair<std::string, int>> &values, std::string &error) {
    values.clear();
    long dynamicCount = 1;
    for (const auto &c : source.dynamics)
        dynamicCount *= c.high - c.low + 1;
    if (dynamicIndex < 0 || dynamicIndex >= dynamicCount || staticIndex < 0 || staticIndex % dynamicCount) {
        error = source.label + ": static index " + std::to_string(staticIndex) + " and dynamic index " +
                std::to_string(dynamicIndex) + " do not fit " + std::to_string(dynamicCount) +
                " dynamic combinations";
        return false;
    }
    long rest = dynamicIndex;
    for (const auto &c : source.dynamics) {
        const int n = c.high - c.low + 1;
        values.emplace_back(c.name, c.low + int(rest % n));
        rest /= n;
    }
    rest = staticIndex / dynamicCount;
    for (const auto &c : source.statics) {
        const int n = c.high - c.low + 1;
        values.emplace_back(c.name, c.low + int(rest % n));
        rest /= n;
    }
    if (rest) {
        error = source.label + ": static index " + std::to_string(staticIndex) + " is beyond the STATIC lines";
        return false;
    }
    return true;
}

bool MetalModuleDefines(const MetalModuleSource &source, int staticIndex, int dynamicIndex, unsigned features,
                        std::vector<std::pair<std::string, int>> &defines, std::string &error) {
    if (!MetalModuleDecode(source, staticIndex, dynamicIndex, defines, error))
        return false;
    // Valve's build defines the shader model for the compiler (fxc_prep.pl: /DSHADER_MODEL_PS_2_B=1).
    const size_t under = source.label.rfind('_');
    std::string model = under == std::string::npos ? "" : source.label.substr(under + 1); // ps20b
    if (model.size() >= 4) {
        for (char &ch : model)
            ch = (char)toupper((unsigned char)ch);
        defines.emplace_back("SHADER_MODEL_" + model.substr(0, 2) + "_" + model.substr(2, 1) + "_" + model.substr(3), 1);
    }
    defines.emplace_back("SOURCE_ALPHA_TEST", features & MetalModuleAlphaTest ? 1 : 0);
    defines.emplace_back("SOURCE_CLIP_PLANE", source.vertex && (features & MetalModuleClipPlane) ? 1 : 0);
    return true;
}

std::string MetalModuleText(const MetalModuleSource &source) {
    return source.text + (source.vertex ? vertexEntry : pixelEntry);
}

id<MTLLibrary> MetalModuleCompile(id<MTLDevice> device, const MetalModuleSource &source, int staticIndex,
                                  int dynamicIndex, std::string &error, unsigned features) {
    std::vector<std::pair<std::string, int>> values;
    if (!MetalModuleDefines(source, staticIndex, dynamicIndex, features, values, error))
        return nil;
    @autoreleasepool {
        NSMutableDictionary *macros = [NSMutableDictionary dictionary];
        for (const auto &v : values)
            macros[[NSString stringWithUTF8String:v.first.c_str()]] = @(v.second);
        MTLCompileOptions *options = [[[MTLCompileOptions alloc] init] autorelease];
        options.preprocessorMacros = macros;
        // Vertex shaders without fast math: Direct3D evaluates their arithmetic as written, and passes that draw the
        // same geometry again (decals, the flashlight, multipass materials) need the same positions to the bit.
        // Pixel shaders with it, as the OpenGL driver compiles its shaders: in safe math they took 6.4 ms of GPU
        // time a frame against 4.9 ms on the 4K bot demo at 60 fps, and the GPU drew 2.16 W against 1.51 W, while
        // six demo frames came out as close to OpenGL or closer (2026-12-09, metal-renderer.md, "Frame time and
        // power"). metal-shaders/tools/precompile.py compiles the bundle's files the same way.
        if (@available(macOS 15.0, *))
            options.mathMode = source.vertex ? MTLMathModeSafe : MTLMathModeFast;
        else
            options.fastMathEnabled = !source.vertex;
        const std::string text = MetalModuleText(source);
        NSError *failure = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:[NSString stringWithUTF8String:text.c_str()]
                                                      options:options
                                                        error:&failure];
        if (!library) {
            error = source.label + " static " + std::to_string(staticIndex) + " dynamic " +
                    std::to_string(dynamicIndex) + " features " + std::to_string(features) + ":";
            for (const auto &v : values)
                error += " " + v.first + "=" + std::to_string(v.second);
            error += "\n" + message(failure);
        }
        return library;
    }
}

id<MTLRenderPipelineState> MetalModuleLink(id<MTLDevice> device, id<MTLLibrary> vertex, id<MTLLibrary> pixel,
                                           std::vector<MetalModuleTexture> &textures, std::string &error,
                                           const MetalModuleTarget &target) {
    textures.clear();
    @autoreleasepool {
        id<MTLFunction> vs = [[vertex newFunctionWithName:@"sourceVertexEntry"] autorelease];
        // The pixel entry's function constants (source_common.metal, sRGB writing in the shader): undefined unless
        // the draw converts.
        MTLFunctionConstantValues *values = [[[MTLFunctionConstantValues alloc] init] autorelease];
        if (target.srgb) {
            const uint32_t srgb = target.srgb;
            [values setConstantValue:&srgb type:MTLDataTypeUInt atIndex:0];
            if (target.shaderBlend) {
                const bool on = true;
                const uint32_t factors[3] = {(uint32_t)target.sourceColor, (uint32_t)target.destinationColor,
                                             (uint32_t)target.colorOperation};
                [values setConstantValue:&on type:MTLDataTypeBool atIndex:1];
                for (int i = 0; i < 3; ++i)
                    [values setConstantValue:&factors[i] type:MTLDataTypeUInt atIndex:2 + i];
            }
        }
        NSError *specialized = nil;
        id<MTLFunction> ps = [[pixel newFunctionWithName:@"sourcePixelEntry" constantValues:values
                                                    error:&specialized] autorelease];
        if (!vs || !ps) {
            error = specialized ? message(specialized) : "entry function missing";
            return nil;
        }
        MTLRenderPipelineDescriptor *d = [[[MTLRenderPipelineDescriptor alloc] init] autorelease];
        d.vertexFunction = vs;
        d.fragmentFunction = ps;
        // The pixel entry writes color 0. The game draws with one color target bound, so the others
        // only need their formats.
        for (int i = 0; i < 4; ++i)
            d.colorAttachments[i].pixelFormat = target.formats[i];
        MTLRenderPipelineColorAttachmentDescriptor *color = d.colorAttachments[0];
        color.writeMask = target.formats[0] == MTLPixelFormatInvalid ? MTLColorWriteMaskNone : target.mask;
        if (target.blend && !target.shaderBlend && target.formats[0] != MTLPixelFormatInvalid) {
            color.blendingEnabled = YES;
            color.sourceRGBBlendFactor = target.sourceColor;
            color.destinationRGBBlendFactor = target.destinationColor;
            color.sourceAlphaBlendFactor = target.sourceAlpha;
            color.destinationAlphaBlendFactor = target.destinationAlpha;
            color.rgbBlendOperation = target.colorOperation;
            color.alphaBlendOperation = target.alphaOperation;
        }
        d.depthAttachmentPixelFormat = target.depth;
        d.stencilAttachmentPixelFormat = target.stencil;
        d.rasterSampleCount = target.samples;
        d.alphaToCoverageEnabled = target.alphaToCoverage;
        NSError *failure = nil;
        MTLRenderPipelineReflection *reflection = nil;
        id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:d
                                                                                options:MTLPipelineOptionBindingInfo
                                                                             reflection:&reflection
                                                                                  error:&failure];
        if (!state) {
            error = message(failure);
            return nil;
        }
        for (id<MTLBinding> binding in reflection.fragmentBindings)
            if (binding.type == MTLBindingTypeTexture && binding.used)
                textures.push_back({(unsigned)binding.index, ((id<MTLTextureBinding>)binding).textureType,
                                    (bool)[(id<MTLTextureBinding>)binding isDepthTexture]});
        return state;
    }
}
