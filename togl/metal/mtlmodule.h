#pragma once
#import <Metal/Metal.h>
#include <string>
#include <utility>
#include <vector>

// One Source shader program ported to Metal by hand: <folder>/<label>.metal, where the label is
// ToGL's program name in lower case, such as lightmappedgeneric_ps20b. The rules for those files
// are in shaders/PORTING.md. Nothing here depends on the engine, so the same code
// runs in the game and in the command-line checker.
struct MetalModuleCombo {
    std::string name;
    int low, high;
};
struct MetalModuleSource {
    std::string label, text;                         // text has every #include "x.metal" pasted in
    std::vector<MetalModuleCombo> statics, dynamics; // in file order; the first is the least significant
    bool vertex;
};
// Variants of a program, each compiled only for the draws that need it. A pixel function that can
// discard is shaded in the GPU's late-depth mode, which picks texture detail along triangle edges
// differently from the shaders OpenGL runs, so only alpha-tested draws get the test compiled in.
enum MetalModuleFeature : unsigned {
    MetalModuleAlphaTest = 1,   // SOURCE_ALPHA_TEST
    // SOURCE_CLIP_PLANE, the one feature of a vertex program: Direct3D's user clip plane. The loader
    // adds a clip distance to VS_OUTPUT and the entry point sets it.
    MetalModuleClipPlane = 2,
};
struct MetalModuleTexture {
    unsigned index; // Direct3D sampler stage, and the Metal texture and sampler index
    MTLTextureType type;
    bool depth; // Declared as a depth texture (depth2d), for comparison sampling of a shadow map.
};

// False with an empty error when the folder has no file for the label.
bool MetalModuleLoad(const std::string &folder, const std::string &label, MetalModuleSource &out,
                     std::string &error);
// ToGL labels a program with its static index, already multiplied by the number of dynamic
// combinations, and with its dynamic index. This turns the two numbers into the combo values.
bool MetalModuleDecode(const MetalModuleSource &source, int staticIndex, int dynamicIndex,
                       std::vector<std::pair<std::string, int>> &values, std::string &error);
// The attachments a pipeline draws into, and the output state that Metal bakes into a pipeline.
struct MetalModuleTarget {
    MTLPixelFormat formats[4] = {MTLPixelFormatInvalid, MTLPixelFormatInvalid, MTLPixelFormatInvalid,
                                 MTLPixelFormatInvalid};
    MTLPixelFormat depth = MTLPixelFormatInvalid, stencil = MTLPixelFormatInvalid;
    int samples = 1;
    bool alphaToCoverage = false;
    bool blend = false;
    MTLBlendFactor sourceColor = MTLBlendFactorOne, destinationColor = MTLBlendFactorZero;
    MTLBlendFactor sourceAlpha = MTLBlendFactorOne, destinationAlpha = MTLBlendFactorZero;
    MTLBlendOperation colorOperation = MTLBlendOperationAdd, alphaOperation = MTLBlendOperationAdd;
    MTLColorWriteMask mask = MTLColorWriteMaskAll;
    // sRGB writing in the shader (source_common.metal): 1 encode, 2 decode, 0 none. With shaderBlend the shader
    // blends with the factors and operation above (color ones; the game blends color and alpha alike) and the
    // pipeline does not.
    unsigned srgb = 0;
    bool shaderBlend = false;
};
// What MetalModuleCompile compiles: the program's text with its entry point, and the macros for a combination
// (its combo values, the shader model, SOURCE_ALPHA_TEST and SOURCE_CLIP_PLANE). The offline compile of the
// shaders shipped compiled ahead (metal-shaders/tools/precompile.py) uses the same two.
bool MetalModuleDefines(const MetalModuleSource &source, int staticIndex, int dynamicIndex, unsigned features,
                        std::vector<std::pair<std::string, int>> &defines, std::string &error);
std::string MetalModuleText(const MetalModuleSource &source);
// Both return an object the caller releases, or nil with the error filled in.
id<MTLLibrary> MetalModuleCompile(id<MTLDevice> device, const MetalModuleSource &source, int staticIndex,
                                  int dynamicIndex, std::string &error, unsigned features = 0);
id<MTLRenderPipelineState> MetalModuleLink(id<MTLDevice> device, id<MTLLibrary> vertex, id<MTLLibrary> pixel,
                                           std::vector<MetalModuleTexture> &textures, std::string &error,
                                           const MetalModuleTarget &target = MetalModuleTarget());
