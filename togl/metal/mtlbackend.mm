//========= Metal device for ToGL ==============================================================
//
// The Metal half of the device; see mtlbackend.h. Built without ARC, like the rest of the port's
// Objective-C++: every new/alloc/copy is released by hand.
//
// Frame model. One command buffer records a frame. Draws and clears go into a render encoder for
// the current target set; texture uploads, copies and readbacks end it and use a blit encoder, so
// every operation runs in the order the game issued it. Present ends the frame: the back buffer is
// drawn into the window's drawable and the command buffer is committed. At most two frames are
// in flight; objects the game deletes are released once the frames that used them are done.
//
//==============================================================================================
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CATransaction.h>
#import <CoreVideo/CoreVideo.h>
#include <IOKit/graphics/IOGraphicsTypes.h>
#include <IOSurface/IOSurface.h>
#include <mach/mach_time.h>
#include <SDL.h>
#ifndef SOURCE_SDL3
#include <SDL_syswm.h>
#endif
#import <OpenGL/gl.h>
#import <OpenGL/glext.h>
#include "mtlbackend.h"
#include "mtlmodule.h"
#define DONT_DEFINE_BOOL
#include "tier0/dbg.h"
#include "tier0/icommandline.h"
#include "tier1/convar.h"
#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <pthread/qos.h>
#include <thread>
#include <limits.h>
#include <pthread.h>
#include <sys/resource.h>
#include <atomic>
#include <map>
#include <mutex>
#include <condition_variable>
#include <chrono>
#include <set>
#include <string>
#include <thread>
#include <unistd.h>
#include <tuple>
#include <unordered_map>
#include <vector>

// SDL keeps its OpenGL view for the launcher; the Metal layer sits on top and only shows frames.
@interface ToGLMetalView : NSView
@end
@implementation ToGLMetalView
- (NSView *)hitTest:(NSPoint)point {
    return nil;
}
- (BOOL)acceptsFirstResponder {
    return NO;
}
@end

namespace mtl {

struct Texture {
    id<MTLTexture> texture = nil;   // storage, in the linear format
    id<MTLTexture> msaa = nil;      // the multisampled image of a multisampled target
    id<MTLTexture> sampled[2] = {}; // views for sampling: [0] linear, [1] sRGB; with the swizzle
    id<MTLTexture> target[2] = {};  // views for drawing: [0] linear, [1] sRGB
    TextureDesc desc = {};
    MTLPixelFormat linear = MTLPixelFormatInvalid, srgb = MTLPixelFormatInvalid;
    SamplerState lastSampler = {};  // what OpenGL would keep on the texture object
    int baseLevel = 0, levels = 0;   // the levels sampling sees; 0 levels: all
    bool sampledOnce = false;
    size_t bytes = 0;               // its memory, for mat_metal_stats
};
struct Buffer {
    id<MTLBuffer> buffer = nil;
    size_t bytes = 0;
    uint64_t used = 0; // the last command buffer that reads it
};

namespace {

ConVar pickPixel("mat_metal_debug_pick", "", 0,
                "Debug: \"x y\". Lists the draws of the frame that cover this pixel of a target, with and without the "
                "depth test, when the frame is read back (a screenshot). \"x y list\" lists every draw of the frame.");
enum { kPickBase = 4096 - 512 };
ConVar traceDraws("mat_metal_trace", "", 0,
                  "Log the render state of draws whose material name contains this text (* for all), once per state.");
ConVar screenStats("mat_metal_stats", "0", 0,
                   "Every this many seconds, print how the frames reached the screen: frames not shown, refreshes "
                   "without a new frame, the longest time between two new pictures.");
ConVar paceFrames("mat_metal_pace", "1", 0,
                  "With vsync, start each frame just in time for the refresh it is meant for, so frames don't queue "
                  "for the screen. 0: start frames as soon as the cap allows, as before 2026-12-08.");
ConVar takeAhead("mat_metal_ahead", "1", 0,
                 "Acquire the next drawable before sampling input when vsync is enabled.");
ConVar syncScreen("mat_metal_sync", "0", 0,
                  "Without vsync, 1: hand frames to the screen at its refresh (the layer's display sync on), as OpenGL "
                  "with a swap interval of 0 does, and show a frame only when no earlier one still waits for the "
                  "screen. 0: each frame to the screen at once (display sync off), sooner but with a kernel cost of "
                  "half a core or more on macOS.");
ConVar drawableGame("mat_metal_drawable_game", "0", 0,
                       "TEST (2026-12-10): fullscreen, hand the screen a picture of the game's own size when that is smaller "
                       "than the panel and of its shape; the display scales it. 0: a picture of the panel's size.");
ConVar clearByLoad("mat_metal_clear_load", "1", 0,
                   "1: a clear of whole targets that begins a render pass is done by the pass's load actions, so the "
                   "pass doesn't load the targets first. 0: drawn as a triangle into the loaded targets, as before "
                   "2026-12-10.");
ConVar convertSrgb("mat_metal_srgb_convert", "1", 0,
                    "1: a draw whose sRGB writing differs from its render pass's writes sRGB in the shader (and blends "
                    "there if it blends), so the pass goes on. 0: the pass ends and one with the other view begins, as "
                    "before 2026-12-10.");
ConVar tracePasses("mat_metal_trace_passes", "", 0,
                   "\"first count\": log every render pass and copy of frames first .. first + count - 1 (frames "
                   "presented since the start): why it began, the draw that began it, its targets.");
ConVar paceLog("mat_metal_pace_log", "0", 0,
                "1: with mat_metal_stats, also list the last 32 frames on the screen: start, present, done on the "
                "GPU, the refresh it was timed for and when it reached the screen.");
ConVar dropCapped("mat_metal_drop_capped", "1", 0,
                  "With vsync off, skip a frame if two drawables are outstanding.");

// the mat_metal_stats lines go to the console and to stderr, which the launch script writes to
// game.log, so a player's session keeps them (Msg reaches only the console).
static void StatsLine(const char *format, ...) {
    char line[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof(line), format, args);
    va_end(args);
    Msg("%s", line);
    fputs(line, stderr);
}

// When the frames reached the screen, from the drawables' presented handlers (another thread).
// Never deleted: these handlers and the blocks queued for the main thread can run after Shutdown, State is gone then.
struct ScreenTimes {
    std::condition_variable returned;
    std::mutex lock;
    std::atomic<int> drawablesWaiting{0}; // handed to the screen, not shown yet
    // Main thread only:
    bool closed = false;             // Shutdown has run: State is gone, start nothing new
    CVDisplayLinkRef link = nullptr; // the screen's refreshes, for pacing without vsync
    uint32_t linkDisplay = 0;
    double refresh = 1.0 / 60; // seconds per refresh of the window's screen
    // the panel's own pixels per point of the screen's current mode (0: not known yet). In a scaled mode (macOS's
    // "looks like" sizes) the desktop is drawn bigger than the panel and shrunk: 3420x2224 for a 2560x1664 panel,
    // 5120x2880 for a 3840x2160 one. Fullscreen, the window's drawable is made the panel's size instead.
    double panelScale = 0;
    CFDataRef icc = nullptr; // the screen's color profile, for mat_metal_sync 2 (presentSurface)
    unsigned iccVersion = 0;
    double slotLead = 0.022; // mat_metal_sync 3: how long before its refresh a frame is handed to the screen
    unsigned slotHold = 0, slotOk = 0, slotMissed = 0;
    double last = 0;           // presentedTime of the last frame on the screen
    double longest = 0;        // the longest time between two frames on the screen
    unsigned onScreen = 0, never = 0, missed = 0;
    // from the start of the engine's frame and from the present to the screen, over the shown frames
    double latencySum = 0, latencyMin = 0, latencyMax = 0, presentSum = 0;
    double latencySquares = 0;  // for the spread of the latency: how evenly frames reach the screen
    unsigned timed = 0;
    // Without vsync, with mat_metal_stats: the screen's refreshes from a display link (a frame's presentedTime
    // is then when it was drawn, not a refresh), and on them the refreshes that got no new frame and the
    // frames that came in a refresh that already had one.
    double linkVblank = 0, linkPeriod = 0;
    double nextWake = 0;
    unsigned gridSkipped = 0, gridDoubled = 0;
    // Where in the refresh each frame replaced the one before: the tear line's height, 0 at the top of the screen
    // and 1 at the bottom (ignoring the blanking interval). Summed as directions on a circle, so a line that stays
    // at one height gives a concentration near 1 and one that moves about gives one near 0.
    double tearCos = 0, tearSin = 0;
    unsigned tears = 0;

    // Frame pacing with vsync (SourceMetalFrameDue): each frame is timed for a refresh and starts `lead` before it.
    bool vsync = false;         // the last Present's
    double period = 0;          // seconds between refreshes, measured from presentedTime
    double vblank = 0;          // a refresh: the presentedTime of the last frame on the screen
    double lead = 0.012;        // how long before its refresh a frame starts
    double planned = 0;         // the refresh the frame being waited for is timed for
    double lastPlanned = 0;     // the refresh the last frame started was timed for
    int interval = 1;           // refreshes per frame
    bool pacing = false;
    double deadline = 0.003;    // how long before the refresh it was timed for a frame must be done to make it
    struct Release { double start, target; } released[8] = {}; // frames started, with their refresh
    unsigned releaseCount = 0;
    struct ReadyAt { double target, ready; } readyLog[8] = {}; // when the GPU finished the last frames
    unsigned readyLogCount = 0;
    double slacks[60] = {};     // this window's frames: done before the refresh they were timed for
    unsigned slackCount = 0;
    double reportSlack = 0;     // the last window's third least, for the report
    unsigned paced = 0, pacedMissed = 0, holdUntil = 0; // paced frames, refreshes they missed; no shortening before
    double cap = 0;             // the frame time of the engine's cap, for the report
    struct Shown { double start, handed, target, ready, t; } log[32] = {}; // the last frames on the screen (mat_metal_pace_log)
    unsigned logCount = 0;
};

// when the engine frame being presented started (engine/sys_engine.cpp, patch 0014), on
// the clock of CACurrentMediaTime; 0 if unknown. With the render thread, the main thread may already
// be running the next frame: then the frame being presented is the one before.
static double FrameStartBeingPresented() {
    static volatile double *starts = (volatile double *)dlsym(RTLD_DEFAULT, "g_flSourceFrameStarts");
    static volatile int *running = (volatile int *)dlsym(RTLD_DEFAULT, "g_nSourceFrameRunning");
    if (!starts || !running)
        return 0;
    return pthread_main_np() || !*running ? starts[1] : starts[0];
}

struct Transient {
    id<MTLBuffer> buffer;
    size_t offset;
    void *cpu;
};
// Chunks of shared memory for per-draw constants and upload staging, returned to the pool when the
// command buffer that used them completes.
struct Chunk {
    void *cpu;
    size_t capacity;
    id<MTLBuffer> buffer;
    size_t used;
    uint64_t serial;
};
const size_t kChunkSize = 4 << 20;

struct ProgramKey {
    std::string name;
    int staticIndex, dynamicIndex;
    unsigned features;
    bool operator<(const ProgramKey &o) const {
        return std::tie(name, staticIndex, dynamicIndex, features) <
               std::tie(o.name, o.staticIndex, o.dynamicIndex, o.features);
    }
};
struct PipelineKey {
    void *vs, *ps;
    MTLPixelFormat formats[4], depth, stencil;
    int samples;
    bool alphaToCoverage, blend;
    MTLBlendFactor source, destination;
    MTLBlendOperation operation;
    unsigned mask;
    unsigned srgb;    // sRGB writing in the shader: 1 encode, 2 decode (MetalModuleTarget)
    bool shaderBlend; // and blending there
    bool operator<(const PipelineKey &o) const { return memcmp(this, &o, sizeof(*this)) < 0; }
};

// Fall back to all 256 registers for unknown programs and skinned draws.
// The first 64 float4s cover c0..57 and the first model matrix at c58..60.
// Only variants with SKINNING set can index the rest of the matrix array.
// The active two-value DYNAMIC declarations preceding SKINNING determine
// its bit in the combo index (MetalModuleDecode, least significant first).
static bool usesRigidRegisters(const ProgramKey &vertex) {
    static const struct {
        const char *name;
        unsigned skinningBit;  // zero for a program with no skinning
    } reviewed[] = {
        {"blurfilter_vs20", 0},
        {"cable_vs20", 0},
        {"depthtodestalpha_vs20", 0},
        {"depthwrite_vs20", 2},
        {"downsample_vs20", 0},
        {"eyeglint_vs20", 0},
        {"eyes_flashlight_vs20", 2},
        {"eyes_vs20", 2},
        {"lightmappedgeneric_decal_vs20", 0},
        {"lightmappedgeneric_flashlight_vs20", 0},
        {"lightmappedgeneric_vs20", 0},
        {"motion_blur_vs20", 0},
        {"particlesphere_vs20", 0},
        {"refract_vs20", 2},
        {"screenspaceeffect_vs20", 0},
        {"shadow_vs20", 0},
        {"shadowmodel_vs20", 2},
        {"shatteredglass_vs20", 0},
        {"sky_vs20", 0},
        {"sprite_vs20", 0},
        {"spritecard_vs20", 0},
        {"teeth_flashlight_vs20", 4},
        {"teeth_vs20", 4},
        {"unlitgeneric_vs20", 4},
        {"unlittwotexture_vs20", 4},
        {"vertexlit_and_unlit_generic_bump_vs20", 4},
        {"vertexlit_and_unlit_generic_vs20", 16},
        {"water_vs20", 0},
        {"watercheap_vs20", 0},
        {"writez_vs20", 0},
    };
    for (const auto &rule : reviewed) {
        if (vertex.name == rule.name)
            return vertex.dynamicIndex >= 0 && !(vertex.dynamicIndex & rule.skinningBit);
    }
    return false;
}

struct Pipeline {
    bool shortVertexRegisters = false;
    id<MTLRenderPipelineState> state;
    std::vector<MetalModuleTexture> textures;
};

struct State {
    // Borrowed bindings are valid for one encoder. A clear can replace state
    // on the same encoder, so it invalidates the bindings as well.
    struct EncoderBindings {
        SamplerState prior[16];
        id<MTLSamplerState> exact[16];
        bool fixedValid;
        DrawState fixed;
        id<MTLTexture> textures[16];
        id<MTLSamplerState> samplers[16];
        id<MTLBuffer> streams[kVertexStreams];
        VertexField fields[kVertexFields];
        bool fieldsValid;
        id<MTLBuffer> constants;
        PipelineKey key;
        const Pipeline *pipeline;
        id<MTLRenderPipelineState> bound;
    } bindings = {};

    // Only whole level-zero, single-sample D32S8 surfaces enter this state.
    Texture *hudDepth = nullptr;
    Texture *pendingHudClear = nullptr;
    unsigned hudColourDraws = 0, hudClears = 0, hudRealized = 0, hudSuperseded = 0, hudFallback = 0;
    id<CAMetalDrawable> directDrawable = nil;
    Texture *directOutput = nullptr;
    id<MTLTexture> privateImage = nil, privateSample[2] = {}, privateTarget[2] = {};
    bool directEligible = false;
    unsigned directPresented = 0, directCopybacks = 0;
    Texture *postScene = nullptr, *postOutput = nullptr, *compositeInput = nullptr;
    unsigned postRotations = 0, postComposites = 0, postFallbacks = 0;
    id<MTLComputePipelineState> exposurePipeline = nil;
    id<MTLComputePipelineState> sumExposurePipeline = nil;
    id<MTLBuffer> exposureResults = nil;
    bool attemptedExposurePipeline = false;
    unsigned char exposureMode[4096] = {};
    unsigned exposureQueries = 0, exposureChecks = 0, exposureDifferences = 0, worstExposureDifference = 0;
    bool auditComposite = false;
    unsigned auditedComposites = 0;
    id<MTLDevice> device = nil;
    id<MTLCommandQueue> queue = nil;
    id<MTLCommandBuffer> cmd = nil;
    id<MTLRenderCommandEncoder> render = nil;
    id<MTLBlitCommandEncoder> blit = nil;
    uint64_t serial = 1;                       // of cmd
    std::atomic<uint64_t> completed{0};
    dispatch_semaphore_t frames = nullptr;
    std::mutex lock;                           // completion handlers vs the render thread
    // targets
    Targets wanted = {}, encoding = {};
    bool targetsChanged = true;
    int targetWidth = 0, targetHeight = 0;
    MTLPixelFormat formats[4] = {}, depthFormat = MTLPixelFormatInvalid, stencilFormat = MTLPixelFormatInvalid;
    int samples = 1;
    // memory
    std::vector<Chunk> chunks, freeChunks;
    size_t chunkPeak = 0, chunkLimit = 0; // the most chunk memory in use: this span of 512 submits, the last
    unsigned collects = 0;
    std::vector<std::pair<uint64_t, id>> dying;   // released once the serial completes
    Buffer *zeros = nullptr;
    // caches
    std::map<std::string, std::pair<bool, MetalModuleSource>> sources;
    std::map<ProgramKey, id<MTLLibrary>> libraries;
    const decltype(libraries)::value_type *recent[1024] = {};
    std::map<PipelineKey, Pipeline> pipelines;
    std::map<uint64_t, id<MTLDepthStencilState>> depthStates;
    std::map<std::tuple<uint64_t, uint32_t, float>, id<MTLSamplerState>> samplers;
    std::map<unsigned, id<MTLTexture>> blanks;
    id<MTLSamplerState> blankSampler = nil;
    std::set<std::string> reports;
    std::map<std::tuple<unsigned, unsigned, unsigned, unsigned, int, bool, bool>, id<MTLRenderPipelineState>> clears;
    std::map<unsigned, id<MTLRenderPipelineState>> copies;
    id<MTLLibrary> utility = nil;
    // textures the game left on each unit, by type: OpenGL keeps one binding per target
    Texture *left[16][3] = {};
    // the window
    ToGLMetalView *view = nil;
    CAMetalLayer *layer = nil;
    uint32_t windowID = 0;
    id<MTLRenderPipelineState> presentPipeline = nil;
    // mat_metal_sync 2 (presentSurface)
    ToGLMetalView *surfaceView = nil;
    CALayer *surfaceLayer = nil;
    bool surfaceVisible = false;
    bool surfaceAsked = false;
    struct Surface {
        IOSurfaceRef surface = nullptr;
        id<MTLTexture> texture = nil;
        std::atomic<bool> busy{false};
    } surfaces[4];
    int surfaceW = 0, surfaceH = 0, surfaceDrawn = 0;
    std::atomic<int> surfaceNewest{-1};
    unsigned surfaceFull = 0; // frames not shown: every surface in use
    unsigned surfaceIcc = 0;  // the screen->iccVersion the surfaces are tagged with
    // mat_metal_sync 3 (presentReady, slotLoop)
    struct Ready {
        id<MTLTexture> texture = nil;
        int state = 0; // 0 free, 1 being drawn, 2 done (the newest), 3 being shown
        unsigned gen = 0;
        double frameStart = 0;
    } ready[3];
    std::mutex readyLock;
    int readyW = 0, readyH = 0;
    unsigned readyGen = 0;
    id<MTLCommandQueue> slotQueue = nil;
    id<MTLSamplerState> slotSampler = nil;
    std::atomic<bool> slotRun{false};
    std::thread slotThread;
    unsigned presented = 0, shown = 0;
    id<CAMetalDrawable> ahead = nil;       // with vsync and mat_metal_ahead: the next frame's, taken after a present
    double lastShown = 0;                  // CACurrentMediaTime of the last present
    double lastPresent = 0, presentGap = 0; // the last Present, and the average time between them
    double refreshAsked = 0;               // when the screen's refresh rate was last asked for
    // mat_metal_stats: kept for the handlers, which can run after the device is gone
    ScreenTimes *screen = new ScreenTimes;
    int linkWanted = -1;             // whether the display link was last asked for
    double lastReport = 0;
    unsigned reportFrames = 0, reportShown = 0;
    unsigned compiles = 0, links = 0; // shader files compiled, pipelines made, since the last report
    unsigned loads = 0;               // shader files loaded compiled ahead, since the last report
    unsigned linksAhead = 0;          // pipelines taken made ahead (the warm-up), since the last report
    double compileTime = 0, linkTime = 0;
    unsigned textureCount = 0, bufferCount = 0;
    size_t textureBytes = 0, bufferBytes = 0;
    // memory made while running, since the last report: buffers made again because the GPU still reads them,
    // new chunks for streamed vertices and constants, new textures
    unsigned renames = 0, newChunks = 0, newTextures = 0;
    unsigned passes = 0, blits = 0, commits = 0, waits = 0; // render passes, copy passes, command buffers, waits for the GPU
    unsigned bigPasses = 0; double passBytes = 0; // passes at least 1920 wide; bytes their attachments load and store
    // why a render pass began: 0 first or other, 1 a copy pass, 2 a submit, 3 a new target cleared, 4 a target freed,
    // 5 a rectangle copy, 6 the present, 7 other targets, 8 the same targets with sRGB writing switched
    unsigned passWhy[9] = {};
    int endWhy = 0;
    // A clear of whole targets that begins a pass: done by the pass's load actions instead of a draw, so the pass
    // doesn't first load what it is about to overwrite. Set by Clear for beginPass; cleared says it was used.
    struct WholeClear {
        bool wanted, color, depth, stencil, cleared;
        float rgba[4], z;
        unsigned value;
    } wholeClear = {};
    unsigned clearsByLoad = 0;
    unsigned srgbConverted = 0, srgbBlended = 0; // draws that wrote sRGB in the shader, and of them blended there
    const char *passBy = nullptr;    // mat_metal_trace_passes: what is about to begin a pass
    int passBlend = -1;
    size_t renameBytes = 0, newChunkBytes = 0;
    // occlusion queries
    id<MTLBuffer> visibility = nil;
    std::vector<int> freeSlots;
    std::vector<uint64_t> slotSerial;
    int activeQuery = -1;
    bool visibilityOn = false;
    // mat_metal_debug_pick: the draws of this frame that touched the pixel, and their visibility slots
    struct Pick {
        std::string what;
        int slot;
    };
    std::vector<Pick> picks;
    std::string folder;
    unsigned draws = 0, skipped = 0;
    size_t pendingUploads = 0; // staging bytes in the command buffer being recorded
};
State *s;
thread_local bool postSnapshotRequested = false;
std::atomic<bool> discardSwap(false);
const bool tryDirect = getenv("CSS_METAL_DIRECT_BLOOM") && !strcmp(getenv("CSS_METAL_DIRECT_BLOOM"), "1");
struct ExposureRegion { unsigned x, y, width, height; int mode; };
thread_local ExposureRegion exposureRegion = {};

bool reportOnce(const std::string &what) {
    return s->reports.insert(what).second;
}

void retire(id object) {
    if (object)
        s->dying.emplace_back(s->serial, object);
}

void collect() {
    const uint64_t done = s->completed.load();
    auto keep = std::remove_if(s->dying.begin(), s->dying.end(), [done](const std::pair<uint64_t, id> &d) {
        if (d.first > done)
            return false;
        [d.second release];
        return true;
    });
    s->dying.erase(keep, s->dying.end());
    size_t inUse = 0;
    for (size_t i = 0; i < s->chunks.size();) {
        if (s->chunks[i].serial <= done && s->chunks[i].serial != s->serial) {
            if (s->chunks[i].buffer.length > kChunkSize)
                [s->chunks[i].buffer release]; // one large upload: not kept
            else {
                s->chunks[i].used = 0;
                s->freeChunks.push_back(s->chunks[i]);
            }
            s->chunks.erase(s->chunks.begin() + i);
        } else
            inUse += s->chunks[i++].buffer.length;
    }
    s->chunkPeak = std::max(s->chunkPeak, inUse);
    if (++s->collects % 512 == 0) {
        s->chunkLimit = s->chunkPeak;
        s->chunkPeak = inUse;
    }
    size_t spare = s->freeChunks.size() * kChunkSize;
    while (!s->freeChunks.empty() && inUse + spare > std::max(s->chunkLimit, s->chunkPeak) + 2 * kChunkSize) {
        [s->freeChunks.back().buffer release];
        s->freeChunks.pop_back();
        spare -= kChunkSize;
    }
}

id<MTLCommandBuffer> commands() {
    if (!s->cmd) {
        @autoreleasepool {
            s->cmd = [[s->queue commandBuffer] retain];
        }
        const uint64_t serial = s->serial;
        std::atomic<uint64_t> *completed = &s->completed;
        [s->cmd addCompletedHandler:^(id<MTLCommandBuffer> done) {
          uint64_t seen = completed->load();
          while (seen < serial && !completed->compare_exchange_weak(seen, serial)) {
          }
          if (done.status == MTLCommandBufferStatusError)
              Warning("Metal: command buffer %llu failed: %s\n", (unsigned long long)serial,
                      done.error.localizedDescription.UTF8String);
        }];
    }
    return s->cmd;
}

void endEncoders() {
    if (s->render) {
        [s->render endEncoding];
        [s->render release];
        s->render = nil;
        s->bindings = {};
        s->targetsChanged = true;
    }
    if (s->blit) {
        [s->blit endEncoding];
        [s->blit release];
        s->blit = nil;
    }
}

id<MTLBlitCommandEncoder> blitEncoder() {
    if (!s->blit) {
        if (s->render)
            s->endWhy = 1;
        endEncoders();
        @autoreleasepool {
            s->blit = [[commands() blitCommandEncoder] retain];
            ++s->blits;
        }
    }
    return s->blit;
}

// Commits what is recorded; the next operation starts a new command buffer.
// The named snapshot owns the original picture. Restore the output before any operation
// other than the stock query, quarter-size bloom, or a complete bloom composite.
void restorePostScene() {
    if (!s->postScene)
        return;
    Texture *src = s->postScene, *dst = s->postOutput;
    [blitEncoder() copyFromTexture:src->texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                       sourceSize:MTLSizeMake(src->desc.width, src->desc.height, 1)
                        toTexture:dst->texture destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    s->postScene = s->postOutput = nullptr;
    ++s->postFallbacks;
}


bool fullHudSurface(const Targets &t) {
    Texture *d = t.depth.texture, *color = t.color[0].texture;
    return d && color && !t.color[1].texture && !t.color[2].texture && !t.color[3].texture &&
        !t.color[0].mip && !t.color[0].face && !t.color[0].slice && !t.depth.mip && !t.depth.face && !t.depth.slice &&
        !d->msaa && !color->msaa && d->texture.textureType == MTLTextureType2D &&
        d->texture.pixelFormat == MTLPixelFormatDepth32Float_Stencil8 && d->texture.sampleCount == 1 &&
        d->desc.width == color->desc.width && d->desc.height == color->desc.height;
}

bool activeHudSurface() {
    return s->hudDepth && s->wanted.depth.texture == s->hudDepth && s->directDrawable &&
        s->wanted.color[0].texture == s->directOutput && fullHudSurface(s->wanted);
}

// A shader, copy or partial update may need the actual storage before the next full clear.
bool realizeHudClear(Texture *t) {
    if (!t || t != s->pendingHudClear)
        return true;
    endEncoders();
    @autoreleasepool {
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.depthAttachment.texture = t->texture;
        pass.depthAttachment.loadAction = MTLLoadActionClear;
        pass.depthAttachment.storeAction = MTLStoreActionStore;
        pass.depthAttachment.clearDepth = 1;
        pass.stencilAttachment.texture = t->texture;
        pass.stencilAttachment.loadAction = MTLLoadActionClear;
        pass.stencilAttachment.storeAction = MTLStoreActionStore;
        pass.stencilAttachment.clearStencil = 0;
        id<MTLRenderCommandEncoder> enc = [commands() renderCommandEncoderWithDescriptor:pass];
        if (!enc)
            return false;
        [enc endEncoding];
    }
    s->pendingHudClear = nullptr;
    if (s->hudDepth == t)
        s->hudDepth = nullptr;
    ++s->hudRealized;
    return true;
}
void finishDirect(bool preserve) {
    if (!s->directDrawable)
        return;
    endEncoders();
    Texture *back = s->directOutput;
    if (preserve) {
        [blitEncoder() copyFromTexture:back->texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                           sourceSize:MTLSizeMake(back->desc.width,back->desc.height,1)
                            toTexture:s->privateImage destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
        ++s->directCopybacks;
    }
    for (int i=0; i<2; ++i) {
        retire(back->target[i]);
        retire(back->sampled[i]);
        back->target[i] = s->privateTarget[i];
        back->sampled[i] = s->privateSample[i];
    }
    retire(back->texture);
    back->texture = s->privateImage;
    [s->directDrawable release];
    s->hudDepth = nullptr;
    s->directDrawable = nil;
    s->directOutput = nullptr;
}

void beginDirect(Texture *back) {
    if (s->directEligible && discardSwap.load() && !s->directDrawable && s->layer &&
        s->screen->drawablesWaiting.load() >= 2) {
        // Allow a nearly complete presentation to free a slot before falling
        // back to the offscreen path. Always recheck the count below.
        std::unique_lock<std::mutex> hold(s->screen->lock);
        s->screen->returned.wait_for(hold, std::chrono::microseconds(150),
                                     [] { return s->screen->drawablesWaiting.load() < 2; });
    }
    if (!s->directEligible || !discardSwap.load() || s->directDrawable || !s->layer ||
        s->screen->drawablesWaiting.load() >= 2 || s->layer.drawableSize.width != back->desc.width ||
        s->layer.drawableSize.height != back->desc.height)
        return;
    id<CAMetalDrawable> drawable = [s->layer nextDrawable];
    if (!drawable || drawable.texture.width != unsigned(back->desc.width) ||
        drawable.texture.height != unsigned(back->desc.height) || drawable.texture.pixelFormat != back->linear)
        return;
    endEncoders();
    s->directDrawable = [drawable retain];
    s->directOutput = back;
    s->hudDepth = fullHudSurface(s->wanted) ? s->wanted.depth.texture : nullptr;
    s->privateImage = back->texture;
    back->texture = [drawable.texture retain];
    for (int i=0; i<2; ++i) {
        s->privateTarget[i] = back->target[i];
        s->privateSample[i] = back->sampled[i];
        back->target[i] = back->sampled[i] = nil;
    }
}

void submit(bool wait) {
    if (!s->cmd)
        return;
    if (s->render)
        s->endWhy = 2;
    endEncoders();
    id<MTLCommandBuffer> cmd = s->cmd;
    s->cmd = nil;
    ++s->commits;
    [cmd commit];
    if (wait)
    {
        ++s->waits;
        [cmd waitUntilCompleted];
    }
    [cmd release];
    ++s->serial;
    s->pendingUploads = 0;
    collect();
}

Transient transient(size_t size, size_t align = 256) {
    for (auto &c : s->chunks) {
        const size_t at = (c.used + align - 1) & ~(align - 1);
        if (c.serial == s->serial && at + size <= c.capacity) {
            c.used = at + size;
            return {c.buffer, at, (char *)c.cpu + at};
        }
    }
    Chunk c = {};
    if (size <= kChunkSize && !s->freeChunks.empty()) {
        c = s->freeChunks.back();
        s->freeChunks.pop_back();
    } else {
        c.buffer = [s->device newBufferWithLength:std::max(size, kChunkSize) options:MTLResourceStorageModeShared];
        ++s->newChunks;
        s->newChunkBytes += c.buffer.length;
        c.capacity = c.buffer.length;
        c.cpu = [c.buffer contents];
    }
    c.serial = s->serial;
    c.used = size;
    s->chunks.push_back(c);
    return {c.buffer, 0, c.cpu};
}

MTLPixelFormat linearFormat(Format f) {
    switch (f) {
    case kFormatBGRA8: return MTLPixelFormatBGRA8Unorm;
    case kFormatR8: return MTLPixelFormatR8Unorm;
    case kFormatRG8: return MTLPixelFormatRG8Unorm;
    case kFormatA8: return MTLPixelFormatA8Unorm;
    case kFormatBC1: return MTLPixelFormatBC1_RGBA;
    case kFormatBC2: return MTLPixelFormatBC2_RGBA;
    case kFormatBC3: return MTLPixelFormatBC3_RGBA;
    case kFormatRGBA16F: return MTLPixelFormatRGBA16Float;
    case kFormatRGBA16: return MTLPixelFormatRGBA16Unorm;
    case kFormatRGBA32F: return MTLPixelFormatRGBA32Float;
    case kFormatR32F: return MTLPixelFormatR32Float;
    case kFormatDepth16: return MTLPixelFormatDepth16Unorm;
    case kFormatDepth32F: return MTLPixelFormatDepth32Float;
    case kFormatDepth32FStencil8: return MTLPixelFormatDepth32Float_Stencil8;
    default: return MTLPixelFormatInvalid;
    }
}
MTLPixelFormat srgbFormat(Format f) {
    switch (f) {
    case kFormatBGRA8: return MTLPixelFormatBGRA8Unorm_sRGB;
    case kFormatR8: return MTLPixelFormatR8Unorm_sRGB;
    case kFormatBC1: return MTLPixelFormatBC1_RGBA_sRGB;
    case kFormatBC2: return MTLPixelFormatBC2_RGBA_sRGB;
    case kFormatBC3: return MTLPixelFormatBC3_RGBA_sRGB;
    default: return MTLPixelFormatInvalid;
    }
}
bool isDepth(MTLPixelFormat f) {
    return f == MTLPixelFormatDepth16Unorm || f == MTLPixelFormatDepth32Float || f == MTLPixelFormatDepth32Float_Stencil8;
}

MTLTextureSwizzleChannels swizzleOf(Swizzle w) {
    switch (w) {
    case kSwizzleOpaque:
        return MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed, MTLTextureSwizzleGreen, MTLTextureSwizzleBlue,
                                             MTLTextureSwizzleOne);
    case kSwizzleLuminance:
        return MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed, MTLTextureSwizzleRed, MTLTextureSwizzleRed,
                                             MTLTextureSwizzleOne);
    case kSwizzleLuminanceAlpha:
        return MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed, MTLTextureSwizzleRed, MTLTextureSwizzleRed,
                                             MTLTextureSwizzleGreen);
    default:
        return MTLTextureSwizzleChannelsDefault;
    }
}

id<MTLTexture> sampledView(Texture *t, bool srgb) {
    const int i = srgb && t->srgb != MTLPixelFormatInvalid ? 1 : 0;
    if (!t->sampled[i]) {
        const int levels = t->levels ? t->levels : (int)t->texture.mipmapLevelCount;
        if (!i && t->desc.swizzle == kSwizzleNone && levels == (int)t->texture.mipmapLevelCount)
            t->sampled[i] = [t->texture retain];
        else
            t->sampled[i] = [t->texture newTextureViewWithPixelFormat:i ? t->srgb : t->linear
                                                          textureType:t->texture.textureType
                                                               levels:NSMakeRange(t->baseLevel, levels)
                                                               slices:NSMakeRange(0, t->texture.arrayLength *
                                                                                         (t->texture.textureType == MTLTextureTypeCube ? 6 : 1))
                                                              swizzle:swizzleOf(t->desc.swizzle)];
    }
    return t->sampled[i];
}

id<MTLTexture> targetView(Texture *t, bool srgb) {
    const int i = srgb && t->srgb != MTLPixelFormatInvalid ? 1 : 0;
    if (!t->target[i])
        t->target[i] = i ? [t->texture newTextureViewWithPixelFormat:t->srgb] : [t->texture retain];
    return t->target[i];
}

// What a sampler reads on a unit with no texture of its type: black with alpha 1, as in OpenGL.
id<MTLTexture> blankTexture(MTLTextureType type) {
    auto found = s->blanks.find((unsigned)type);
    if (found != s->blanks.end())
        return found->second;
    MTLTextureDescriptor *d = [[[MTLTextureDescriptor alloc] init] autorelease];
    d.textureType = type;
    d.pixelFormat = MTLPixelFormatRGBA8Unorm;
    d.width = d.height = 1;
    d.storageMode = MTLStorageModeShared;
    d.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> t = [s->device newTextureWithDescriptor:d];
    const uint8_t black[4] = {0, 0, 0, 255};
    for (int face = 0; t && face < (type == MTLTextureTypeCube ? 6 : 1); ++face)
        [t replaceRegion:MTLRegionMake3D(0, 0, 0, 1, 1, 1)
             mipmapLevel:0
                   slice:face
               withBytes:black
             bytesPerRow:4
           bytesPerImage:4];
    return s->blanks[(unsigned)type] = t;
}

MTLCompareFunction compare(unsigned gl) {
    return gl >= GL_NEVER && gl <= GL_ALWAYS ? (MTLCompareFunction)(gl - GL_NEVER) : MTLCompareFunctionAlways;
}

MTLStencilOperation stencilOp(unsigned gl) {
    switch (gl) {
    case GL_ZERO: return MTLStencilOperationZero;
    case GL_REPLACE: return MTLStencilOperationReplace;
    case GL_INCR: return MTLStencilOperationIncrementClamp;
    case GL_DECR: return MTLStencilOperationDecrementClamp;
    case GL_INVERT: return MTLStencilOperationInvert;
    case GL_INCR_WRAP: return MTLStencilOperationIncrementWrap;
    case GL_DECR_WRAP: return MTLStencilOperationDecrementWrap;
    default: return MTLStencilOperationKeep;
    }
}

MTLBlendFactor blendFactor(unsigned gl) {
    switch (gl) {
    case GL_ZERO: return MTLBlendFactorZero;
    case GL_ONE: return MTLBlendFactorOne;
    case GL_SRC_COLOR: return MTLBlendFactorSourceColor;
    case GL_ONE_MINUS_SRC_COLOR: return MTLBlendFactorOneMinusSourceColor;
    case GL_SRC_ALPHA: return MTLBlendFactorSourceAlpha;
    case GL_ONE_MINUS_SRC_ALPHA: return MTLBlendFactorOneMinusSourceAlpha;
    case GL_DST_COLOR: return MTLBlendFactorDestinationColor;
    case GL_ONE_MINUS_DST_COLOR: return MTLBlendFactorOneMinusDestinationColor;
    case GL_DST_ALPHA: return MTLBlendFactorDestinationAlpha;
    case GL_ONE_MINUS_DST_ALPHA: return MTLBlendFactorOneMinusDestinationAlpha;
    case GL_SRC_ALPHA_SATURATE: return MTLBlendFactorSourceAlphaSaturated;
    case GL_CONSTANT_COLOR: return MTLBlendFactorBlendColor;
    case GL_ONE_MINUS_CONSTANT_COLOR: return MTLBlendFactorOneMinusBlendColor;
    case GL_CONSTANT_ALPHA: return MTLBlendFactorBlendAlpha;
    case GL_ONE_MINUS_CONSTANT_ALPHA: return MTLBlendFactorOneMinusBlendAlpha;
    default: return MTLBlendFactorOne;
    }
}

MTLBlendOperation blendOperation(unsigned gl) {
    switch (gl) {
    case GL_FUNC_SUBTRACT: return MTLBlendOperationSubtract;
    case GL_FUNC_REVERSE_SUBTRACT: return MTLBlendOperationReverseSubtract;
    case GL_MIN: return MTLBlendOperationMin;
    case GL_MAX: return MTLBlendOperationMax;
    default: return MTLBlendOperationAdd;
    }
}

id<MTLDepthStencilState> depthState(const DrawState &d) {
    // OpenGL ignores depth writes when the depth test is off, and so does a disabled stencil test.
    const bool test = d.depthTest, write = d.depthTest && d.depthWrite;
    uint64_t key = (uint64_t)test | (uint64_t)write << 1 | (uint64_t)(test ? d.depthFunction - GL_NEVER : 7) << 2;
    if (d.stencil) {
        key |= 1ull << 5;
        for (int f = 0; f < 2; ++f) {
            const uint64_t face = (uint64_t)(d.stencilFunction[f] - GL_NEVER) | (uint64_t)stencilOp(d.stencilFail[f]) << 3 |
                                  (uint64_t)stencilOp(d.stencilDepthFail[f]) << 6 | (uint64_t)stencilOp(d.stencilPass[f]) << 9;
            key |= face << (6 + 12 * f);
        }
        key |= (uint64_t)(d.stencilReadMask & 0xff) << 30 | (uint64_t)(d.stencilWriteMask & 0xff) << 38;
    }
    auto found = s->depthStates.find(key);
    if (found != s->depthStates.end())
        return found->second;
    MTLDepthStencilDescriptor *desc = [[[MTLDepthStencilDescriptor alloc] init] autorelease];
    desc.depthCompareFunction = test ? compare(d.depthFunction) : MTLCompareFunctionAlways;
    desc.depthWriteEnabled = write;
    if (d.stencil) {
        for (int f = 0; f < 2; ++f) {
            MTLStencilDescriptor *st = [[[MTLStencilDescriptor alloc] init] autorelease];
            st.stencilCompareFunction = compare(d.stencilFunction[f]);
            st.stencilFailureOperation = stencilOp(d.stencilFail[f]);
            st.depthFailureOperation = stencilOp(d.stencilDepthFail[f]);
            st.depthStencilPassOperation = stencilOp(d.stencilPass[f]);
            st.readMask = d.stencilReadMask & 0xff;
            st.writeMask = d.stencilWriteMask & 0xff;
            if (f)
                desc.backFaceStencil = st;
            else
                desc.frontFaceStencil = st;
        }
    }
    return s->depthStates[key] = [s->device newDepthStencilStateWithDescriptor:desc];
}

// ToGL's mapping of Direct3D sampler state to OpenGL (GLMTexSamplingParams::SetToTarget), in Metal.
id<MTLSamplerState> samplerState(const SamplerState &st) {
    const uint64_t bits = (uint64_t)st.addressU | (uint64_t)st.addressV << 3 | (uint64_t)st.addressW << 6 |
                          (uint64_t)st.minFilter << 9 | (uint64_t)st.magFilter << 12 | (uint64_t)st.mipFilter << 15 |
                          (uint64_t)st.maxAnisotropy << 18 | (uint64_t)st.minLod << 24 | (uint64_t)st.compare << 32;
    auto key = std::make_tuple(bits, st.borderColor, st.lodBias);
    auto found = s->samplers.find(key);
    if (found != s->samplers.end())
        return found->second;
    // ToGL numbers the address modes itself (dxabstract_types.h): wrap 0, clamp 1, border 2.
    auto mode = [](unsigned v) {
        switch (v) {
        case 0: return MTLSamplerAddressModeRepeat;
        case 1: return MTLSamplerAddressModeClampToEdge;
        case 2: return MTLSamplerAddressModeClampToBorderColor;
        default: return MTLSamplerAddressModeRepeat;
        }
    };
    MTLSamplerDescriptor *d = [[[MTLSamplerDescriptor alloc] init] autorelease];
    d.sAddressMode = mode(st.addressU);
    d.tAddressMode = mode(st.addressV);
    d.rAddressMode = mode(st.addressW);
    if (st.borderColor == 0xff000000)
        d.borderColor = MTLSamplerBorderColorOpaqueBlack;
    else if (st.borderColor == 0xffffffff)
        d.borderColor = MTLSamplerBorderColorOpaqueWhite;
    else
        d.borderColor = MTLSamplerBorderColorTransparentBlack;
    // D3DTEXF_NONE 0, POINT 1, LINEAR 2, ANISOTROPIC 3
    d.minFilter = st.minFilter >= 2 ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
    d.magFilter = st.magFilter >= 2 ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
    d.mipFilter = st.mipFilter == 0 ? MTLSamplerMipFilterNotMipmapped
                  : st.mipFilter == 1 ? MTLSamplerMipFilterNearest : MTLSamplerMipFilterLinear;
    d.maxAnisotropy = std::max(1u, std::min(kMaxAnisotropy, st.maxAnisotropy));
    d.lodMinClamp = st.minLod;
    if (@available(macOS 26.0, *))
        d.lodBias = st.lodBias;
    if (st.compare)
        d.compareFunction = MTLCompareFunctionLessEqual;
    d.supportArgumentBuffers = NO;
    return s->samplers[key] = [s->device newSamplerStateWithDescriptor:d];
}

struct Warm {
    std::mutex lock;
    std::map<ProgramKey, id<MTLLibrary>> ready; // compiled ahead, not yet asked for
    std::set<ProgramKey> listed;                // in the profile's list
    std::set<ProgramKey> used;                  // compiled by the game itself: no use ahead
    FILE *list = nullptr;                       // the profile's list, to add to
    unsigned compiled = 0;
    unsigned shipped = 0; // in the lists and compiled in the bundle: nothing to do
    struct Pipe {
        ProgramKey vs, ps;
        PipelineKey target; // vs and ps null
        bool operator<(const Pipe &o) const {
            if (vs < o.vs || o.vs < vs)
                return vs < o.vs;
            if (ps < o.ps || o.ps < ps)
                return ps < o.ps;
            return target < o.target;
        }
    };
    std::map<Pipe, Pipeline> pipes; // made ahead, not yet asked for
    std::set<Pipe> pipesDone;       // made by the game itself: no use ahead
    std::set<Pipe> pipesListed;     // in the profile's list
    FILE *pipeList = nullptr;       // the profile's list, to add to
    unsigned pipesMade = 0;
};
Warm *warm = nullptr; // never freed: the thread can outlive the device

MetalModuleTarget targetOf(const PipelineKey &k) {
    MetalModuleTarget target;
    memcpy(target.formats, k.formats, sizeof(target.formats));
    target.depth = k.depth;
    target.stencil = k.stencil;
    target.samples = k.samples;
    target.alphaToCoverage = k.alphaToCoverage;
    target.blend = k.blend;
    target.sourceColor = target.sourceAlpha = k.source;
    target.destinationColor = target.destinationAlpha = k.destination;
    target.colorOperation = target.alphaOperation = k.operation;
    target.mask = (MTLColorWriteMask)k.mask;
    target.srgb = k.srgb;
    target.shaderBlend = k.shaderBlend;
    return target;
}

// A pipeline as a line of text, in the lists and in the coverage log: the two programs (name, static, dynamic,
// features) and the key (formats f0 to f3, depth, stencil, samples, alphaToCoverage, blend, source, destination,
// operation, mask; MTLPixelFormat, MTLBlendFactor and MTLBlendOperation numbers), then, only for a draw that writes
// sRGB in the shader (since 2026-12-10), srgb and shaderBlend; lines without them read as 0.
std::string pipeText(const Warm::Pipe &p) {
    const PipelineKey &k = p.target;
    char line[512];
    int n = snprintf(line, sizeof(line), "%s %d %d %u %s %d %d %u %d %d %d %d %d %d %d %d %d %d %d %d %u",
                     p.vs.name.c_str(), p.vs.staticIndex, p.vs.dynamicIndex, p.vs.features, p.ps.name.c_str(),
                     p.ps.staticIndex, p.ps.dynamicIndex, p.ps.features, (int)k.formats[0], (int)k.formats[1],
                     (int)k.formats[2], (int)k.formats[3], (int)k.depth, (int)k.stencil, k.samples,
                     (int)k.alphaToCoverage, (int)k.blend, (int)k.source, (int)k.destination, (int)k.operation, k.mask);
    if (k.srgb && n > 0 && n < (int)sizeof(line))
        snprintf(line + n, sizeof(line) - n, " %u %d", k.srgb, (int)k.shaderBlend);
    return line;
}

bool readPipeList(const std::string &path, std::vector<Warm::Pipe> &pipes) {
    FILE *f = fopen(path.c_str(), "r");
    if (!f)
        return false;
    char line[512], vs[128], ps[128];
    while (fgets(line, sizeof(line), f)) {
        int n[16], shaderBlend = 0;
        unsigned vf, pf, mask, srgb = 0;
        const int got = sscanf(line, "%127s %d %d %u %127s %d %d %u %d %d %d %d %d %d %d %d %d %d %d %d %u %u %d", vs,
                               &n[0], &n[1], &vf, ps, &n[2], &n[3], &pf, &n[4], &n[5], &n[6], &n[7], &n[8], &n[9],
                               &n[10], &n[11], &n[12], &n[13], &n[14], &n[15], &mask, &srgb, &shaderBlend);
        if (got != 21 && got != 23)
            continue;
        Warm::Pipe p;
        p.vs = {vs, n[0], n[1], vf};
        p.ps = {ps, n[2], n[3], pf};
        memset(&p.target, 0, sizeof(p.target)); // compared with memcmp, padding included
        for (int i = 0; i < 4; ++i)
            p.target.formats[i] = (MTLPixelFormat)n[4 + i];
        p.target.depth = (MTLPixelFormat)n[8];
        p.target.stencil = (MTLPixelFormat)n[9];
        p.target.samples = n[10];
        p.target.alphaToCoverage = n[11] != 0;
        p.target.blend = n[12] != 0;
        p.target.source = (MTLBlendFactor)n[13];
        p.target.destination = (MTLBlendFactor)n[14];
        p.target.operation = (MTLBlendOperation)n[15];
        p.target.mask = mask;
        p.target.srgb = got == 23 ? srgb : 0;
        p.target.shaderBlend = got == 23 && shaderBlend;
        pipes.push_back(p);
    }
    fclose(f);
    return true;
}

bool readWarmList(const std::string &path, std::vector<ProgramKey> &keys) {
    FILE *f = fopen(path.c_str(), "r");
    if (!f)
        return false;
    char name[128];
    int staticIndex, dynamicIndex;
    unsigned features;
    while (fscanf(f, "%127s %d %d %u", name, &staticIndex, &dynamicIndex, &features) == 4)
        keys.push_back({name, staticIndex, dynamicIndex, features});
    fclose(f);
    return true;
}

std::string compiledPath(const std::string &folder, const ProgramKey &key) {
    static const bool off = getenv("CSS_METAL_NO_PRECOMPILED") && *getenv("CSS_METAL_NO_PRECOMPILED") == '1';
    if (off || folder.empty())
        return std::string();
    std::string path = folder + "/compiled/" + key.name + "/" + std::to_string(key.staticIndex) + "_" +
                       std::to_string(key.dynamicIndex) + "_" + std::to_string(key.features) + ".metallib";
    return access(path.c_str(), R_OK) ? std::string() : path;
}

id<MTLLibrary> loadCompiled(id<MTLDevice> device, const std::string &folder, const ProgramKey &key) {
    const std::string path = compiledPath(folder, key);
    if (path.empty())
        return nil;
    // Read into memory and close the file: a library made from a file URL keeps the file open for as long as the
    // library lives, and the device keeps every library it loads. With hundreds loaded the game reached macOS's
    // limit of 256 open files and could no longer open its own files (configs, shader sources, maps).
    FILE *f = fopen(path.c_str(), "rb");
    if (!f) {
        Warning("Metal: cannot open %s\n", path.c_str());
        return nil;
    }
    fseek(f, 0, SEEK_END);
    const long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    void *bytes = size > 0 ? malloc(size) : nullptr;
    const bool read = bytes && fread(bytes, 1, size, f) == (size_t)size;
    fclose(f);
    if (!read) {
        free(bytes);
        Warning("Metal: cannot read %s\n", path.c_str());
        return nil;
    }
    @autoreleasepool {
        dispatch_data_t data = dispatch_data_create(bytes, size, nullptr, DISPATCH_DATA_DESTRUCTOR_FREE);
        NSError *error = nil;
        id<MTLLibrary> lib = [device newLibraryWithData:data error:&error];
        if (!lib)
            Warning("Metal: cannot load %s: %s\n", path.c_str(), error.localizedDescription.UTF8String);
        return lib;
    }
}

// macOS starts a process with a limit of 256 open files; the game opens VPKs, logs, sounds and maps besides the
// device's own files. Raise it to what the system allows.
void raiseOpenFileLimit() {
    struct rlimit r;
    if (getrlimit(RLIMIT_NOFILE, &r) != 0)
        return;
    const rlim_t want = std::min<rlim_t>(r.rlim_max, OPEN_MAX);
    if (r.rlim_cur < want) {
        const rlim_t before = r.rlim_cur;
        r.rlim_cur = want;
        if (setrlimit(RLIMIT_NOFILE, &r) == 0)
            Msg("Metal: open file limit %llu, was %llu\n", (unsigned long long)want, (unsigned long long)before);
    }
}

void startWarm(id<MTLDevice> device, const std::string &folder) {
    raiseOpenFileLimit();
    warm = new Warm;
    std::vector<ProgramKey> mine, keys;
    std::vector<Warm::Pipe> myPipes, pipes;
    const char *listPath = getenv("CSS_METAL_SHADER_LIST");
    if (listPath && *listPath) {
        readWarmList(listPath, mine);
        warm->listed.insert(mine.begin(), mine.end());
        warm->list = fopen(listPath, "a");
    }
    const char *pipePath = getenv("CSS_METAL_PIPELINE_LIST");
    if (pipePath && *pipePath) {
        readPipeList(pipePath, myPipes);
        warm->pipesListed.insert(myPipes.begin(), myPipes.end());
        warm->pipeList = fopen(pipePath, "a");
    }
    keys = mine;
    pipes = myPipes;
    if (!folder.empty()) {
        readWarmList(folder + "/warm-list.txt", keys);
        readPipeList(folder + "/pipeline-list.txt", pipes);
    }
    if ((keys.empty() && pipes.empty()) || folder.empty())
        return;
    // each once, in the order of the lists: the player's own first
    std::vector<ProgramKey> order;
    std::set<ProgramKey> seen;
    for (const ProgramKey &key : keys)
        if (seen.insert(key).second)
            order.push_back(key);
    std::vector<Warm::Pipe> pipeOrder;
    std::set<Warm::Pipe> pipeSeen;
    for (const Warm::Pipe &p : pipes)
        if (pipeSeen.insert(p).second)
            pipeOrder.push_back(p);
    struct Job {
        std::vector<ProgramKey> order;
        std::vector<Warm::Pipe> pipes;
        std::atomic<size_t> next{0}, nextPipe{0};
        std::atomic<int> running{3};
        double start = CACurrentMediaTime();
    };
    Job *job = new Job;
    job->order.swap(order);
    job->pipes.swap(pipeOrder);
    Warm *w = warm;
    for (int i = 0; i < 3; ++i) {
        [device retain];
        std::thread([w, device, folder, job]() {
            pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
            std::map<std::string, std::pair<bool, MetalModuleSource>> sources;
            auto fromSource = [&](const ProgramKey &key) -> id<MTLLibrary> {
                auto source = sources.find(key.name);
                if (source == sources.end()) {
                    std::pair<bool, MetalModuleSource> loaded;
                    std::string error;
                    loaded.first = MetalModuleLoad(folder, key.name, loaded.second, error);
                    source = sources.emplace(key.name, loaded).first;
                }
                if (!source->second.first)
                    return nil;
                std::string error;
                return MetalModuleCompile(device, source->second.second, key.staticIndex, key.dynamicIndex, error,
                                          key.features);
            };
            for (size_t i; (i = job->next++) < job->order.size();) {
                const ProgramKey &key = job->order[i];
                {
                    std::lock_guard<std::mutex> hold(w->lock);
                    if (w->ready.count(key) || w->used.count(key))
                        continue;
                }
                if (!compiledPath(folder, key).empty()) { // compiled ahead: the game loads it when it needs it
                    std::lock_guard<std::mutex> hold(w->lock);
                    ++w->shipped;
                    continue;
                }
                @autoreleasepool {
                    id<MTLLibrary> lib = fromSource(key);
                    if (!lib)
                        continue;
                    std::lock_guard<std::mutex> hold(w->lock);
                    if (w->used.count(key)) { // the game compiled it meanwhile
                        [lib release];
                        continue;
                    }
                    w->ready[key] = lib;
                    ++w->compiled;
                }
            }
            // then the pipelines, from this thread's own copies of the shader files (a pipeline doesn't depend on
            // which copy it was made from)
            std::map<ProgramKey, id<MTLLibrary>> libs;
            auto lib = [&](const ProgramKey &key) -> id<MTLLibrary> {
                auto found = libs.find(key);
                if (found != libs.end())
                    return found->second;
                id<MTLLibrary> l = nil;
                {
                    std::lock_guard<std::mutex> hold(w->lock);
                    auto ready = w->ready.find(key);
                    if (ready != w->ready.end())
                        l = [ready->second retain];
                }
                if (!l)
                    l = loadCompiled(device, folder, key);
                if (!l)
                    l = fromSource(key);
                libs[key] = l;
                return l;
            };
            for (size_t i; (i = job->nextPipe++) < job->pipes.size();) {
                const Warm::Pipe &p = job->pipes[i];
                {
                    std::lock_guard<std::mutex> hold(w->lock);
                    if (w->pipesDone.count(p))
                        continue;
                }
                @autoreleasepool {
                    id<MTLLibrary> vs = lib(p.vs), ps = lib(p.ps);
                    if (!vs || !ps)
                        continue;
                    Pipeline made = {};
                    std::string error;
                    made.state = MetalModuleLink(device, vs, ps, made.textures, error, targetOf(p.target));
                    if (!made.state)
                        continue;
                    std::lock_guard<std::mutex> hold(w->lock);
                    if (w->pipesDone.count(p) || !w->pipes.emplace(p, made).second) {
                        [made.state release]; // the game made it meanwhile
                        continue;
                    }
                    ++w->pipesMade;
                }
            }
            for (auto &l : libs)
                [l.second release];
            [device release];
            if (--job->running == 0) {
                // to the console and game.log
                char line[384];
                snprintf(line, sizeof(line), "Metal shaders: of %zu combinations in the lists, %u were compiled in the "
                         "bundle and %u were compiled now; of %zu pipelines in the lists, %u were made ahead; in "
                         "%.1f s\n", job->order.size(), w->shipped, w->compiled, job->pipes.size(), w->pipesMade,
                         CACurrentMediaTime() - job->start);
                fputs(line, stderr);
                delete job;
            }
        }).detach();
    }
}

// CSS_METAL_USE_LOG=1 writes a line to game.log for each first use of a shader combination and each
// pipeline made, for the coverage runs (shaders/tools/coverage.py):
//   SourceShaderUse: <time> <name> <static> <dynamic> <features> <from> <ms> <material>   (time: CACurrentMediaTime)
//     from: ahead (compiled in the bundle), warm (compiled at start from a list), source (compiled now),
//     failed (did not compile), missing (no shader file)
//   SourceShaderPipeline: <time> <ms> <from> <pipeline as in the lists (pipeText)>
//     from: warm (made ahead at start from a list), made (made now), failed
bool useLog() {
    static const bool on = getenv("CSS_METAL_USE_LOG") && *getenv("CSS_METAL_USE_LOG") == '1';
    return on;
}

const char *boundMaterial() {
    static const char *(*bound)() = (const char *(*)())dlsym(RTLD_DEFAULT, "SourceBoundMaterial");
    const char *name = bound ? bound() : nullptr;
    return name && *name ? name : "-";
}

void logUse(const ProgramKey &key, const char *from, double start) {
    if (!useLog())
        return;
    char line[512];
    snprintf(line, sizeof(line), "SourceShaderUse: %.3f %s %d %d %u %s %.2f %s\n", CACurrentMediaTime(),
             key.name.c_str(), key.staticIndex, key.dynamicIndex, key.features, from,
             (CACurrentMediaTime() - start) * 1000, boundMaterial());
    fputs(line, stderr);
}

id<MTLLibrary> libraryFirst(const ProgramKey &key, const char *name, int staticIndex, int dynamicIndex,
                            unsigned features, const char *&from);

id<MTLLibrary> library(const char *name, int staticIndex, int dynamicIndex, unsigned features) {
    // The pointer picks a bucket only. Verify the full key against a stable map node,
    // including cached failures and labels whose storage was reused.
    const auto address = reinterpret_cast<uintptr_t>(name);
    const size_t idx = (address >> 4) ^ (address >> 13) ^ (unsigned(staticIndex) * 31u)
                    ^ (unsigned(dynamicIndex) * 17u) ^ (features * 7u);
    auto &entry = s->recent[idx & 1023];
    if (entry && entry->first.staticIndex == staticIndex && entry->first.dynamicIndex == dynamicIndex &&
        entry->first.features == features && !strcmp(entry->first.name.c_str(), name)) {
        return entry->second;
    }
    ProgramKey key{name, staticIndex, dynamicIndex, features};
    auto found = s->libraries.find(key);
    if (found != s->libraries.end()) {
        entry = &*found;
        return found->second;
    }
    const double start = CACurrentMediaTime();
    const char *from = "source";
    id<MTLLibrary> lib = libraryFirst(key, name, staticIndex, dynamicIndex, features, from);
    logUse(key, from, start);
    return lib;
}

id<MTLLibrary> libraryFirst(const ProgramKey &key, const char *name, int staticIndex, int dynamicIndex,
                            unsigned features, const char *&from) {
    if (warm) {
        std::lock_guard<std::mutex> hold(warm->lock);
        auto ready = warm->ready.find(key);
        if (ready != warm->ready.end()) {
            id<MTLLibrary> lib = ready->second;
            warm->ready.erase(ready);
            from = "warm";
            // from the bundle's list: the profile's list keeps it too, in case a later bundle drops it
            if (warm->list && warm->listed.insert(key).second) {
                fprintf(warm->list, "%s %d %d %u\n", key.name.c_str(), staticIndex, dynamicIndex, features);
                fflush(warm->list);
            }
            return s->libraries[key] = lib;
        }
    }
    if (id<MTLLibrary> lib = loadCompiled(s->device, s->folder, key)) {
        from = "ahead";
        ++s->loads;
        return s->libraries[key] = lib;
    }
    auto source = s->sources.find(key.name);
    if (source == s->sources.end()) {
        std::pair<bool, MetalModuleSource> loaded;
        std::string error;
        loaded.first = MetalModuleLoad(s->folder, key.name, loaded.second, error);
        if (!error.empty())
            Warning("Metal shader file %s: %s\n", name, error.c_str());
        else if (!loaded.first && reportOnce(std::string("missing ") + name))
            Warning("Metal: no shader file for %s\n", name);
        source = s->sources.emplace(key.name, loaded).first;
    }
    id<MTLLibrary> lib = nil;
    if (source->second.first) {
        std::string error;
        const double start = CACurrentMediaTime();
        lib = MetalModuleCompile(s->device, source->second.second, staticIndex, dynamicIndex, error, features);
        ++s->compiles;
        s->compileTime += CACurrentMediaTime() - start;
        if (!lib) {
            Warning("Metal shader file: %s\n", error.c_str());
            from = "failed";
        } else if (warm) {
            // for the warm-up at the next start
            std::lock_guard<std::mutex> hold(warm->lock);
            warm->used.insert(key);
            if (warm->list && warm->listed.insert(key).second) {
                fprintf(warm->list, "%s %d %d %u\n", key.name.c_str(), staticIndex, dynamicIndex, features);
                fflush(warm->list);
            }
        }
    } else
        from = "missing";
    s->libraries[key] = lib;
    return lib;
}

// mat_metal_trace_passes: whether this frame is in the logged window.
bool tracingPasses() {
    const char *v = tracePasses.GetString();
    if (!v[0])
        return false;
    unsigned first = 0, count = 0;
    if (sscanf(v, "%u %u", &first, &count) != 2)
        return false;
    return s->presented >= first && s->presented < first + count;
}

void keepEncoding() {
    if (!s->render || s->wanted.srgb == s->encoding.srgb)
        return;
    Targets same = s->wanted;
    same.srgb = s->encoding.srgb;
    if (!memcmp(&same, &s->encoding, sizeof(Targets)))
        s->wanted.srgb = s->encoding.srgb;
}

bool isSrgbView(MTLPixelFormat f) {
    return f == MTLPixelFormatBGRA8Unorm_sRGB || f == MTLPixelFormatR8Unorm_sRGB;
}

// How color 0 of the pass being recorded must be written for a draw that wanted sRGB writing `want` (before
// keepEncoding): 0 as the view writes it, 1 encoded in the shader, 2 decoded in the shader.
unsigned srgbConversion(bool want) {
    const Texture *t = s->encoding.color[0].texture;
    if (!t || s->formats[0] == MTLPixelFormatInvalid)
        return 0;
    const bool draw = want && t->srgb != MTLPixelFormatInvalid, view = isSrgbView(s->formats[0]);
    return draw == view ? 0 : draw ? 1 : 2;
}

// A blend the shader can do: not with the constant blend color, which only the pipeline's blending has here.
bool shaderCanBlend(const DrawState &st) {
    for (unsigned f : {st.blendSource, st.blendDestination})
        if (f == GL_CONSTANT_COLOR || f == GL_ONE_MINUS_CONSTANT_COLOR || f == GL_CONSTANT_ALPHA ||
            f == GL_ONE_MINUS_CONSTANT_ALPHA)
            return false;
    return true;
}

// The pass for the wanted targets, if it is not the one being recorded.
bool beginPassInPool();
bool beginPass() {
    if (s->render && !s->targetsChanged &&
        (!s->pendingHudClear || s->wanted.depth.texture != s->pendingHudClear)) {
        return true;
    }
    @autoreleasepool {
        Texture *pending = s->pendingHudClear;
        if (!pending || s->wanted.depth.texture != pending)
            return beginPassInPool();
        const auto &clear = s->wholeClear;
        // When a new pass opens with its own full clear, the new values replace the logical HUD clear.
        const bool newAttachment = !s->render || s->encoding.depth.texture != pending;
        if (newAttachment && fullHudSurface(s->wanted) && clear.wanted && clear.depth && clear.stencil) {
            const bool begun = beginPassInPool();
            if (begun && s->wholeClear.cleared) {
                s->pendingHudClear = nullptr;
                ++s->hudSuperseded;
                return true;
            }
            if (!begun)
                return false;
        }
        return realizeHudClear(pending) && beginPassInPool();
    }
}
bool beginPassInPool() {
    if (s->render && !s->targetsChanged)
        return true;
    if (s->render && !memcmp(&s->wanted, &s->encoding, sizeof(Targets))) {
        s->targetsChanged = false;
        return true;
    }
    const bool wasSrgb = s->encoding.srgb;
    if (s->render) {
        Targets same = s->wanted;
        same.srgb = s->encoding.srgb;
        s->endWhy = !memcmp(&same, &s->encoding, sizeof(Targets)) ? 8 : 7;
    }
    if (s->blit || s->render)
        endEncoders();
    const Targets &t = s->wanted;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    int w = 0, h = 0;
    bool any = false;
    s->samples = 1;
    for (int i = 0; i < 4; ++i) {
        s->formats[i] = MTLPixelFormatInvalid;
        Texture *tex = t.color[i].texture;
        if (!tex)
            continue;
        id<MTLTexture> view = targetView(tex, t.srgb);
        MTLRenderPassColorAttachmentDescriptor *a = pass.colorAttachments[i];
        a.texture = view;
        a.level = t.color[i].mip;
        a.slice = t.color[i].face;
        a.depthPlane = t.color[i].slice;
        a.loadAction = MTLLoadActionLoad;
        a.storeAction = MTLStoreActionStore;
        s->formats[i] = view.pixelFormat;
        w = std::max<int>(1, (int)view.width >> t.color[i].mip);
        h = std::max<int>(1, (int)view.height >> t.color[i].mip);
        any = true;
        tex->sampledOnce = true;
    }
    auto &clear = s->wholeClear;
    if (clear.wanted && clear.color && t.color[0].texture) {
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(clear.rgba[0], clear.rgba[1], clear.rgba[2], clear.rgba[3]);
        clear.cleared = true;
    }
    s->depthFormat = s->stencilFormat = MTLPixelFormatInvalid;
    if (Texture *d = t.depth.texture) {
        pass.depthAttachment.texture = d->texture;
        pass.depthAttachment.level = t.depth.mip;
        pass.depthAttachment.slice = t.depth.face;
        pass.depthAttachment.loadAction = MTLLoadActionLoad;
        pass.depthAttachment.storeAction = MTLStoreActionStore;
        s->depthFormat = d->texture.pixelFormat;
        if (clear.wanted && clear.depth) {
            pass.depthAttachment.loadAction = MTLLoadActionClear;
            pass.depthAttachment.clearDepth = clear.z;
            clear.cleared = true;
        }
        if (s->depthFormat == MTLPixelFormatDepth32Float_Stencil8) {
            pass.stencilAttachment.texture = d->texture;
            pass.stencilAttachment.level = t.depth.mip;
            pass.stencilAttachment.slice = t.depth.face;
            pass.stencilAttachment.loadAction = MTLLoadActionLoad;
            pass.stencilAttachment.storeAction = MTLStoreActionStore;
            s->stencilFormat = s->depthFormat;
            if (clear.wanted && clear.stencil) {
                pass.stencilAttachment.loadAction = MTLLoadActionClear;
                pass.stencilAttachment.clearStencil = clear.value & 0xff;
                clear.cleared = true;
            }
        }
        if (!any) {
            w = std::max<int>(1, (int)d->texture.width >> t.depth.mip);
            h = std::max<int>(1, (int)d->texture.height >> t.depth.mip);
            any = true;
        }
    }
    if (!any)
        return false;
    if (s->visibility)
        pass.visibilityResultBuffer = s->visibility;
    s->render = [[commands() renderCommandEncoderWithDescriptor:pass] retain];
    if (!s->render)
        return false;
    ++s->passes;
    ++s->passWhy[s->endWhy];
    if (tracingPasses())
        Msg("Metal pass: frame %u why %d srgb %d->%d %dx%d color %d depth %d by %s blend %d\n", s->presented, s->endWhy,
            (int)wasSrgb, (int)t.srgb, w, h, (int)s->formats[0], (int)s->depthFormat, s->passBy ? s->passBy : "?",
            s->passBlend);
    s->passBy = nullptr;
    s->passBlend = -1;
    s->endWhy = 0;
    {
        auto bpp = [](MTLPixelFormat f) -> double {
            switch (f) {
            case MTLPixelFormatRGBA16Float: case MTLPixelFormatRGBA16Unorm: return 8;
            case MTLPixelFormatRGBA32Float: return 16;
            case MTLPixelFormatDepth32Float_Stencil8: return 5;
            case MTLPixelFormatDepth16Unorm: case MTLPixelFormatR8Unorm: case MTLPixelFormatA8Unorm: return f == MTLPixelFormatDepth16Unorm ? 2 : 1;
            default: return 4;
            }
        };
        double bytes = 0;
        for (int i = 0; i < 4; ++i)
            if (s->formats[i] != MTLPixelFormatInvalid)
                bytes += bpp(s->formats[i]);
        if (s->depthFormat != MTLPixelFormatInvalid)
            bytes += bpp(s->depthFormat);
        s->passBytes += 2 * bytes * w * h;
        if (w >= 1920)
            ++s->bigPasses;
    }
    s->encoding = t;
    s->targetsChanged = false;
    s->targetWidth = w;
    s->targetHeight = h;
    s->visibilityOn = false;
    if (s->activeQuery >= 0) {
        [s->render setVisibilityResultMode:MTLVisibilityResultModeCounting offset:s->activeQuery * 8];
        s->visibilityOn = true;
    }
    return true;
}

MTLScissorRect scissorRect(const DrawState &d) {
    int x0 = 0, y0 = 0, x1 = s->targetWidth, y1 = s->targetHeight;
    if (d.scissor) {
        x0 = std::max(x0, d.scissorBox[0]);
        y0 = std::max(y0, d.scissorBox[1]);
        x1 = std::min(x1, d.scissorBox[0] + d.scissorBox[2]);
        y1 = std::min(y1, d.scissorBox[1] + d.scissorBox[3]);
    }
    if (x1 <= x0 || y1 <= y0)
        return {0, 0, 0, 0};
    return {(NSUInteger)x0, (NSUInteger)y0, (NSUInteger)(x1 - x0), (NSUInteger)(y1 - y0)};
}

// Metal, like OpenGL, counts the constant depth bias in steps of the depth format. The engine sends two kinds of
// value (ApplyZBias in shaderapidx8.cpp):
// - For the frame's depth (Depth32Float_Stencil8), Direct3D 9's, which is added to depth as it is (Source uses
//   -2^-18 for decals). At the far end of the range (0.5 to 1), where decals fight walls, a step of Depth32Float
//   is 2^-24. ToGL passes the value to OpenGL unchanged, which makes it almost nothing, and a decal far away then
//   lost to its wall here (de_dust2, decals/bills04a).
// - For a shadow map (Depth16Unorm: the flashlight's and env_projectedtexture's), mat_depthbias_shadowmap, which
//   ToGL already gives in OpenGL's steps (40, shaderdevicedx8.cpp). Times 2^24 it moved every shadow caster to
//   the far end, and nothing was in shadow.
float depthBiasSteps(float units) {
    return s->depthFormat == MTLPixelFormatDepth16Unorm ? units : units * 16777216.0f;
}

// Draw state that is not part of a pipeline or a depth-stencil state.
void encodeDelta(const DrawState &d, const DrawState &p) {
    id<MTLRenderCommandEncoder> e = s->render;
    if (memcmp(d.viewport, p.viewport, sizeof(d.viewport)) || memcmp(d.depthRange, p.depthRange, sizeof(d.depthRange)))
        [e setViewport:MTLViewport{(double)d.viewport[0], (double)d.viewport[1], (double)d.viewport[2],
                                   (double)d.viewport[3], d.depthRange[0], d.depthRange[1]}];
    if (d.scissor  !=  p.scissor || (d.scissor && memcmp(d.scissorBox, p.scissorBox, sizeof(d.scissorBox))))
        [e setScissorRect:scissorRect(d)];
    if (d.cull != p.cull || (d.cull && (d.cullFace != p.cullFace || d.frontFace != p.frontFace))) {
        if (d.cull) {
            [e setCullMode:d.cullFace == GL_FRONT ? MTLCullModeFront : MTLCullModeBack];
            [e setFrontFacingWinding:d.frontFace == GL_CCW ? MTLWindingClockwise : MTLWindingCounterClockwise];
        } else
            [e setCullMode:MTLCullModeNone];
    }
    if (d.polygonMode != p.polygonMode)
        [e setTriangleFillMode:d.polygonMode == GL_LINE ? MTLTriangleFillModeLines : MTLTriangleFillModeFill];
    if (d.biasUnits != p.biasUnits || d.biasFactor != p.biasFactor)
        [e setDepthBias:depthBiasSteps(d.biasUnits) slopeScale:d.biasFactor clamp:0];
    if (d.depthTest != p.depthTest || d.depthWrite != p.depthWrite || d.depthFunction != p.depthFunction ||
        d.stencil || p.stencil)
        [e setDepthStencilState:depthState(d)];
    if (d.stencilRef != p.stencilRef)
        [e setStencilReferenceValue:d.stencilRef & 0xff];
    if (memcmp(d.blendColor, p.blendColor, sizeof(d.blendColor)))
        [e setBlendColorRed:d.blendColor[0] green:d.blendColor[1] blue:d.blendColor[2] alpha:d.blendColor[3]];
}

void encodeFixed(const DrawState &d) {
    id<MTLRenderCommandEncoder> e = s->render;
    [e setViewport:MTLViewport{(double)d.viewport[0], (double)d.viewport[1], (double)d.viewport[2],
                               (double)d.viewport[3], d.depthRange[0], d.depthRange[1]}];
    [e setScissorRect:scissorRect(d)];
    if (d.cull) {
        [e setCullMode:d.cullFace == GL_FRONT ? MTLCullModeFront : MTLCullModeBack];
        [e setFrontFacingWinding:d.frontFace == GL_CCW ? MTLWindingClockwise : MTLWindingCounterClockwise];
    } else
        [e setCullMode:MTLCullModeNone];
    [e setTriangleFillMode:d.polygonMode == GL_LINE ? MTLTriangleFillModeLines : MTLTriangleFillModeFill];
    [e setDepthBias:depthBiasSteps(d.biasUnits) slopeScale:d.biasFactor clamp:0];
    [e setDepthStencilState:depthState(d)];
    [e setStencilReferenceValue:d.stencilRef & 0xff];
    [e setBlendColorRed:d.blendColor[0] green:d.blendColor[1] blue:d.blendColor[2] alpha:d.blendColor[3]];
}

// Mirrors SourceConstants in metal-shaders/source_common.metal.
struct alignas(16) Constants {
    float vc[256][4], pc[32][4];
    int vi[16][4];
    float screen[4], clipPlane[4];
    uint32_t vb, pb, alphaFunc;
    float alphaRef;
};
static_assert(sizeof(Constants) == 4912, "Metal shader file layout");

MTLTextureType typeOf(Texture *t) {
    return t->desc.type == kTextureCube ? MTLTextureTypeCube :
           t->desc.type == kTexture3D ? MTLTextureType3D : MTLTextureType2D;
}
int typeIndex(MTLTextureType t) {
    return t == MTLTextureTypeCube ? 1 : t == MTLTextureType3D ? 2 : 0;
}

void logDraw(const Draw &d, const char *what) {
    char line[512];
    snprintf(line, sizeof(line), "Metal: %s (vs %s/%d/%d ps %s/%d/%d material %s)", what, d.vsName, d.vsStatic,
             d.vsDynamic, d.psName, d.psStatic, d.psDynamic, d.material ? d.material : "?");
    if (reportOnce(line))
        Warning("%s\n", line);
}

} // namespace

bool Init() {
    if (s)
        return true;
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device)
        return false;
    s = new State;
    s->device = device;
    s->queue = [device newCommandQueue];
    s->frames = dispatch_semaphore_create(2);
    const char *folder = getenv("CSS_METAL_SHADERS");
    s->folder = folder ? folder : "";
    s->zeros = CreateBuffer(4096);
    memset(BufferContents(s->zeros), 0, 4096);
    s->visibility = [device newBufferWithLength:4096 * 8 options:MTLResourceStorageModeShared];
    s->slotSerial.assign(4096, 0);
    for (int i = kPickBase - 1; i >= 0; --i) // the slots above kPickBase are mat_metal_debug_pick's
        s->freeSlots.push_back(i);
    NSString *source =
        @"#include <metal_stdlib>\nusing namespace metal;\n"
         "struct Out { float4 pos [[position]]; float2 uv; };\n"
         "vertex Out fullVS(uint i [[vertex_id]], constant float4 &r [[buffer(0)]]) {\n"
         "  float2 uv = float2((i << 1) & 2, i & 2);\n"
         "  return {float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), r.xy + uv * r.zw}; }\n"
         "fragment float4 copyPS(Out i [[stage_in]], texture2d<float> image [[texture(0)]],\n"
         "                       sampler smp [[sampler(0)]]) { return image.sample(smp, i.uv); }\n"
         "fragment float4 presentPS(Out i [[stage_in]], texture2d<float> image [[texture(0)]],\n"
         "                          sampler smp [[sampler(0)]]) { return float4(image.sample(smp, i.uv).rgb, 1); }\n"
         "struct ClearOut { float4 pos [[position]]; };\n"
         "vertex ClearOut clearVS(uint i [[vertex_id]], constant float4 &c [[buffer(0)]]) {\n"
         "  float2 uv = float2((i << 1) & 2, i & 2);\n"
         "  return {float4(uv.x * 2 - 1, 1 - uv.y * 2, c.x, 1)}; }\n"
         "fragment float4 clearPS(constant float4 &c [[buffer(0)]]) { return c; }\n";
    NSError *error = nil;
    s->utility = [device newLibraryWithSource:source options:nil error:&error];
    if (!s->utility) {
        Warning("Metal: utility shaders: %s\n", error.localizedDescription.UTF8String);
        return false;
    }
    Msg("Metal device: %s, shader files from %s\n", device.name.UTF8String,
        s->folder.empty() ? "(none: CSS_METAL_SHADERS is not set)" : s->folder.c_str());
    if (!warm)
        startWarm(device, s->folder);
    return true;
}

static void stopSlots();
static void stopDisplayLink(ScreenTimes *screen);

void Shutdown() {
    if (!s)
        return;
    finishDirect(true);
    submit(true);
    Msg("Metal device: %u draws, %u skipped, %u frames, %u shown\n", s->draws, s->skipped, s->presented, s->shown);
    collect();
    // The process is ending or the device is being recreated; caches go with the device.
    stopSlots();
    [s->exposurePipeline release];
    [s->sumExposurePipeline release];
    [s->exposureResults release];
    if (s->view) {
        ToGLMetalView *view = s->view;
        ScreenTimes *screen = s->screen;
        void (^remove)(void) = ^{
          // SDL runs the main thread's queue once more while it quits: what is still queued finds this set
          screen->closed = true;
          stopDisplayLink(screen);
          [view removeFromSuperview];
          [view release];
        };
        if ([NSThread isMainThread])
            remove();
        else
            dispatch_sync(dispatch_get_main_queue(), remove);
    }
    // Not deleted: the completed handlers of frames already sent to the GPU write to it, and they can come later.
    // The process is ending, or a new device gets a State of its own.
    s = nullptr;
}

const char *DeviceName() {
    return s ? s->device.name.UTF8String : "none";
}
uint64_t CurrentSerial() {
    return s->serial;
}
uint64_t CompletedSerial() {
    return s->completed.load();
}

Texture *CreateTextureInPool(const TextureDesc &desc);
Texture *CreateTexture(const TextureDesc &desc) {
    @autoreleasepool {
        return CreateTextureInPool(desc);
    }
}
Texture *CreateTextureInPool(const TextureDesc &desc) {
    Texture *t = new Texture;
    t->desc = desc;
    t->linear = linearFormat(desc.format);
    t->srgb = desc.srgbView ? srgbFormat(desc.format) : MTLPixelFormatInvalid;
    MTLTextureDescriptor *d = [[[MTLTextureDescriptor alloc] init] autorelease];
    d.textureType = desc.type == kTextureCube ? MTLTextureTypeCube
                    : desc.type == kTexture3D ? MTLTextureType3D : MTLTextureType2D;
    d.pixelFormat = t->linear;
    d.width = std::max(1, desc.width);
    d.height = std::max(1, desc.height);
    d.depth = desc.type == kTexture3D ? std::max(1, desc.depth) : 1;
    d.mipmapLevelCount = std::max(1, desc.mips);
    d.storageMode = MTLStorageModePrivate;
    // Selecting a mip, a swizzle or the matching sRGB format preserves the component layout.
    // Omitting PixelFormatView lets Metal compress eligible textures.
    d.usage = MTLTextureUsageShaderRead | (desc.renderTarget ? MTLTextureUsageRenderTarget : 0);
    t->texture = [s->device newTextureWithDescriptor:d];
    ++s->newTextures;
    if (!t->texture) {
        Warning("Metal: cannot make a %dx%dx%d texture of format %d (%s)\n", desc.width, desc.height, desc.depth,
                (int)desc.format, desc.label ? desc.label : "?");
        delete t;
        return nullptr;
    }
    if (desc.label)
        t->texture.label = [NSString stringWithUTF8String:desc.label];
    // A new render target starts black, as OpenGL's do here in practice; a texture starts with
    // whatever the game writes before it is drawn.
    if (desc.renderTarget) {
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        const int faces = desc.type == kTextureCube ? 6 : 1;
        for (int f = 0; f < faces; ++f) {
            if (isDepth(t->linear)) {
                pass.depthAttachment.texture = t->texture;
                pass.depthAttachment.slice = f;
                pass.depthAttachment.loadAction = MTLLoadActionClear;
                pass.depthAttachment.clearDepth = 1;
                pass.depthAttachment.storeAction = MTLStoreActionStore;
                if (t->linear == MTLPixelFormatDepth32Float_Stencil8) {
                    pass.stencilAttachment.texture = t->texture;
                    pass.stencilAttachment.slice = f;
                    pass.stencilAttachment.loadAction = MTLLoadActionClear;
                    pass.stencilAttachment.storeAction = MTLStoreActionStore;
                }
            } else {
                pass.colorAttachments[0].texture = t->texture;
                pass.colorAttachments[0].slice = f;
                pass.colorAttachments[0].loadAction = MTLLoadActionClear;
                pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
                pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            }
            if (s->render)
                s->endWhy = 3;
            endEncoders();
            [[commands() renderCommandEncoderWithDescriptor:pass] endEncoding];
        }
    }
    t->bytes = t->texture.allocatedSize;
    s->textureBytes += t->bytes;
    ++s->textureCount;
    return t;
}

void ReleaseTexture(Texture *t) {
    if (t && t == s->directOutput)
        finishDirect(true);
    if (t && (t == s->postScene || t == s->postOutput))
        restorePostScene();
    if (!t)
        return;
    if (s->pendingHudClear == t) s->pendingHudClear = nullptr;
    if (s->hudDepth == t) s->hudDepth = nullptr;
    for (auto &unit : s->left)
        for (auto &l : unit)
            if (l == t)
                l = nullptr;
    for (int i = 0; i < 4; ++i)
        if (s->wanted.color[i].texture == t)
            s->wanted.color[i].texture = nullptr;
    if (s->wanted.depth.texture == t)
        s->wanted.depth.texture = nullptr;
    // A pass that draws into it is still being recorded: finish it first.
    bool encoding = s->encoding.depth.texture == t;
    for (int i = 0; i < 4; ++i)
        encoding = encoding || s->encoding.color[i].texture == t;
    if (encoding) {
        if (s->render)
            s->endWhy = 4;
        endEncoders();
        memset(&s->encoding, 0, sizeof(s->encoding));
    }
    retire(t->texture);
    retire(t->msaa);
    for (int i = 0; i < 2; ++i) {
        retire(t->sampled[i]);
        retire(t->target[i]);
    }
    s->textureBytes -= t->bytes;
    --s->textureCount;
    delete t;
}

void TextureSize(Texture *t, int mip, int &w, int &h) {
    w = std::max<int>(1, (int)t->texture.width >> mip);
    h = std::max<int>(1, (int)t->texture.height >> mip);
}

void UploadTexture(Texture *t, int face, int mip, int x, int y, int z, int w, int h, int d, const void *data,
                   size_t rowBytes, size_t imageBytes, size_t bytes) {
    if (t && (t == s->postScene || t == s->postOutput))
        restorePostScene();
    if (!t || !data || w <= 0 || h <= 0 || d <= 0 || !bytes)
        return;
    if (!realizeHudClear(t)) return;
    Transient staging = transient(bytes, 256);
    memcpy(staging.cpu, data, bytes);
    [blitEncoder() copyFromBuffer:staging.buffer
                     sourceOffset:staging.offset
                sourceBytesPerRow:rowBytes
              sourceBytesPerImage:t->texture.textureType == MTLTextureType3D ? imageBytes : 0
                       sourceSize:MTLSizeMake(w, h, d)
                        toTexture:t->texture
                 destinationSlice:face
                 destinationLevel:mip
                destinationOrigin:MTLOriginMake(x, y, z)];
    // Loading a map uploads gigabytes without a frame in between: commit now and then, so the
    // staging memory is reused instead of growing with the whole level.
    s->pendingUploads += bytes;
    if (s->pendingUploads > (256u << 20))
        submit(false);
}

bool ReadTexture(Texture *t, int face, int mip, void *data, size_t rowBytes, size_t imageBytes) {
    if (t && t == s->postOutput)
        restorePostScene();
    if (!t)
        return false;
    if (!realizeHudClear(t)) return false;
    if (!strcmp(traceDraws.GetString(), "*"))
        Msg("Metal trace read %s (%dx%d fmt %d) face %d mip %d\n", t->desc.label ? t->desc.label : "?", t->desc.width,
            t->desc.height, (int)t->linear, face, mip);
    const int w = std::max<int>(1, (int)t->texture.width >> mip), h = std::max<int>(1, (int)t->texture.height >> mip),
              d = t->texture.textureType == MTLTextureType3D ? std::max<int>(1, (int)t->texture.depth >> mip) : 1;
    id<MTLBuffer> out = [s->device newBufferWithLength:imageBytes * d options:MTLResourceStorageModeShared];
    if (!out)
        return false;
    [blitEncoder() copyFromTexture:t->texture
                       sourceSlice:face
                       sourceLevel:mip
                      sourceOrigin:MTLOriginMake(0, 0, 0)
                        sourceSize:MTLSizeMake(w, h, d)
                          toBuffer:out
                 destinationOffset:0
            destinationBytesPerRow:rowBytes
          destinationBytesPerImage:t->texture.textureType == MTLTextureType3D ? imageBytes : 0];
    submit(true);
    memcpy(data, out.contents, imageBytes * d);
    [out release];
    if (!s->picks.empty()) {
        Msg("Metal pick %s: %d draws so far this frame\n", pickPixel.GetString(), (int)s->picks.size() / 2);
        const bool every = strstr(pickPixel.GetString(), "list") != nullptr;
        for (size_t i = 0; i < s->picks.size(); ++i) {
            const uint64_t n = ((const uint64_t *)s->visibility.contents)[s->picks[i].slot];
            if (n || (every && i % 2 == 0))
                Msg("Metal pick %zu %s: %llu\n", i / 2, s->picks[i].what.c_str(), (unsigned long long)n);
        }
    }
    return true;
}

Buffer *CreateBuffer(size_t length) {
    Buffer *b = new Buffer;
    b->buffer = [s->device newBufferWithLength:std::max<size_t>(length, 16) options:MTLResourceStorageModeShared];
    b->bytes = b->buffer.allocatedSize;
    s->bufferBytes += b->bytes;
    ++s->bufferCount;
    return b;
}
void ReleaseBuffer(Buffer *b) {
    if (!b)
        return;
    retire(b->buffer);
    s->bufferBytes -= b->bytes;
    --s->bufferCount;
    delete b;
}
void *BufferContents(Buffer *b) {
    return b->buffer.contents;
}

void *LockBuffer(Buffer *b, bool discard, bool noOverwrite) {
    if (!noOverwrite && b->used > s->completed.load()) {
        id<MTLBuffer> fresh = [s->device newBufferWithLength:b->buffer.length options:MTLResourceStorageModeShared];
        ++s->renames;
        s->renameBytes += b->buffer.length;
        if (fresh) {
            if (!discard)
                memcpy(fresh.contents, b->buffer.contents, b->buffer.length);
            retire(b->buffer);
            b->buffer = fresh;
            b->used = 0;
        }
    }
    return b->buffer.contents;
}

void SetTextureLevels(Texture *t, int base, int count) {
    if (!t || (t->baseLevel == base && t->levels == count))
        return;
    t->baseLevel = std::max(0, base);
    t->levels = std::max(0, std::min(count, (int)t->texture.mipmapLevelCount - t->baseLevel));
    for (int i = 0; i < 2; ++i) {
        retire(t->sampled[i]);
        t->sampled[i] = nil;
    }
}
size_t BufferLength(Buffer *b) {
    return b->buffer.length;
}

void SetTargets(const Targets &in) {
    // sRGB writing changes nothing for color targets without an sRGB view (float targets, depth-only shadow
    // maps; targetView), so it must not end the pass there.
    Targets t;
    memcpy(&t, &in, sizeof(Targets));
    if (t.srgb) {
        bool any = false;
        for (const Attachment &a : t.color)
            any = any || (a.texture && a.texture->srgb != MTLPixelFormatInvalid);
        t.srgb = any;
    }
    if (memcmp(&t, &s->wanted, sizeof(Targets))) {
        s->wanted = t;
        s->targetsChanged = true;
    }
}

extern "C" __attribute__((visibility("default"))) void SourceMetalMeterRegion(int x, int y, int width, int height, int mode) {
    exposureRegion = {unsigned(x), unsigned(y), unsigned(width), unsigned(height), mode};
    if (s) s->auditComposite = mode == 3;
}

static bool computeExposure(const Draw &draw) {
    const ExposureRegion &r = exposureRegion;
    const DrawState &st = draw.state;
    if (r.mode < 2 || !r.width || !r.height || draw.textures[0] != s->postScene ||
        r.x + r.width > unsigned(s->postScene->desc.width) || r.y + r.height > unsigned(s->postScene->desc.height) ||
        !st.alphaTest || st.alphaFunction != GL_GREATER || st.alphaRef != 0.f ||
        (st.scissor && (st.scissorBox[0] > int(r.x) || st.scissorBox[1] > int(r.y) ||
                        st.scissorBox[0] + st.scissorBox[2] < int(r.x + r.width) ||
                        st.scissorBox[1] + st.scissorBox[3] < int(r.y + r.height))) ||
        (st.depthTest && st.depthFunction != GL_ALWAYS && st.depthFunction != GL_LEQUAL)) {
        if (reportOnce("exposure compute state"))
            StatsLine("Metal exposure fallback: texture=%d rect=%u,%u %ux%u alpha=%u/%.3f test=%d depth=%d/%u scissor=%d\n",
                      draw.textures[0] == s->postScene,r.x,r.y,r.width,r.height,st.alphaFunction,st.alphaRef,
                      st.alphaTest,st.depthTest,st.depthFunction,st.scissor);
        return false;
    }
    if (!s->attemptedExposurePipeline) {
        s->attemptedExposurePipeline = true;
        const char *source = R"metal(
#include <metal_stdlib>
using namespace metal;
kernel void countRange(texture2d<float, access::read> scene [[texture(0)]],
                       constant uint4 &r [[buffer(0)]], constant float4 &range [[buffer(1)]],
                       device uint *counts [[buffer(2)]], uint2 tile [[threadgroup_position_in_grid]],
                       uint2 local [[thread_position_in_threadgroup]],
                       uint lane [[thread_index_in_simdgroup]], uint simd [[simdgroup_index_in_threadgroup]],
                       uint sims [[simdgroups_per_threadgroup]]) {
    threadgroup uint subtotals[32];
    uint n = 0;
    uint2 p = tile * uint2(128,8) + local;
    if (p.y < r.w)
        for (uint k = 0; k < 4; ++k, p.x += 32)
            if (p.x < r.z) {
                float3 rgb = scene.read(r.xy + p).rgb * range.z;
                float lum = dot(rgb, float3(0.2125f, 0.7154f, 0.0721f));
                n += (lum >= range.x && lum <= range.y);
            }
    n = simd_sum(n);
    if (!lane) subtotals[simd] = n;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!simd) {
        uint total = simd_sum(lane < sims ? subtotals[lane] : 0u);
        if (!lane) counts[tile.y * ((r.z + 127) / 128) + tile.x] = total;
    }
}
kernel void sumTiles(device const uint *counts [[buffer(0)]], constant uint &length [[buffer(1)]],
                     device uint *result [[buffer(2)]], uint i [[thread_position_in_grid]],
                     uint lane [[thread_index_in_simdgroup]], uint simd [[simdgroup_index_in_threadgroup]]) {
    threadgroup uint subtotals[8];
    uint n = 0;
    for (uint k=i; k<length; k+=256) n += counts[k];
    n = simd_sum(n);
    if (!lane) subtotals[simd] = n;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!simd) {
        n = simd_sum(lane < 8 ? subtotals[lane] : 0u);
        if (!lane) *result = n;
    }
}
)metal";
        NSError *error = nil;
        id<MTLLibrary> lib = [s->device newLibraryWithSource:[NSString stringWithUTF8String:source] options:nil error:&error];
        id<MTLFunction> fn = [lib newFunctionWithName:@"countRange"];
        if (fn) s->exposurePipeline = [s->device newComputePipelineStateWithFunction:fn error:&error];
        [fn release];
        fn = [lib newFunctionWithName:@"sumTiles"];
        if (fn) s->sumExposurePipeline = [s->device newComputePipelineStateWithFunction:fn error:&error];
        [fn release];
        [lib release];
        if (s->exposurePipeline && s->sumExposurePipeline)
            s->exposureResults = [s->device newBufferWithLength:sizeof(uint32_t) * 4096 options:MTLResourceStorageModeShared];
        else
            Warning("Metal exposure compute: %s\n", error.localizedDescription.UTF8String);
    }
    if (!s->exposurePipeline || !s->exposureResults || s->exposurePipeline.threadExecutionWidth != 32 ||
        s->sumExposurePipeline.threadExecutionWidth != 32)
        return false;
    const int slot = s->activeQuery;
    NSUInteger offset = sizeof(uint32_t) * slot;
    endEncoders();
    const unsigned columns = (r.width+127)/128, rows = (r.height+7)/8, tiles = columns*rows;
    Transient partial = transient(tiles * sizeof(uint32_t), 256);
    id<MTLComputeCommandEncoder> encoder = [commands() computeCommandEncoder];
    if (!encoder)
        return false;
    [encoder setComputePipelineState:s->exposurePipeline];
    [encoder setTexture:sampledView(s->postScene, draw.samplers[0].srgb) atIndex:0];
    [encoder setBytes:&r length:4 * sizeof(unsigned) atIndex:0];
    [encoder setBytes:draw.pc length:4 * sizeof(float) atIndex:1];
    [encoder setBuffer:partial.buffer offset:partial.offset atIndex:2];
    [encoder dispatchThreadgroups:MTLSizeMake(columns,rows,1) threadsPerThreadgroup:MTLSizeMake(32,8,1)];
    [encoder memoryBarrierWithScope:MTLBarrierScopeBuffers];
    [encoder setComputePipelineState:s->sumExposurePipeline];
    [encoder setBuffer:partial.buffer offset:partial.offset atIndex:0];
    [encoder setBytes:&tiles length:sizeof(tiles) atIndex:1];
    [encoder setBuffer:s->exposureResults offset:offset atIndex:2];
    [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)];
    [encoder endEncoding];
    s->exposureMode[slot] = r.mode;
    ++s->exposureQueries;
    return r.mode == 2;
}


// The same materials must pass the depth check and retain the panel's sRGB view.
static bool isWinPanelDecoration(const char *material) {
    return material &&
           (!strcasecmp(material, "vgui/../hud/win_panel_bgstar") ||
            !strcasecmp(material, "vgui/../hud/avatar_glow_64") ||
            !strcasecmp(material, "vgui/../hud/win_panel_mvpstar"));
}

bool drawKeepsUniformHud(const Draw &draw) {
    const DrawState &st = draw.state;
    const bool clear = s->pendingHudClear && s->pendingHudClear == s->hudDepth;
    if (s->activeQuery >= 0 || (st.depthTest && st.depthWrite))
        return false;
    if (st.depthTest && st.depthFunction != GL_ALWAYS) {
        // These scoreboard shaders output colour only. Fixed clipping and viewport put fragment Z
        // in [0,1], so unbiased LEQUAL against the known clear depth passes, including at Z=1.
        const bool hudMaterial = draw.material && (!strcasecmp(draw.material,"vgui/avatar_default_64") ||
                                               !strcasecmp(draw.material,"vgui/avatar_default-t_64") ||
                                               isWinPanelDecoration(draw.material));
        if (!clear || !hudMaterial || !draw.psName || strcmp(draw.psName,"vertexlit_and_unlit_generic_ps20b") ||
            st.depthFunction != GL_LEQUAL || st.biasUnits || st.biasFactor || st.clipPlane ||
            !(st.depthRange[0] >= 0 && st.depthRange[0] <= 1 && st.depthRange[1] >= 0 && st.depthRange[1] <= 1))
            return false;
    }
    if (!st.stencil) return true;
    if (!clear) return false;
    const unsigned ref = st.stencilRef & st.stencilReadMask & 255, mask = st.stencilWriteMask & 255;
    for (int f=0; f<2; ++f) {
        const unsigned fn=st.stencilFunction[f], op=st.stencilPass[f];
        const bool passes=fn==GL_ALWAYS || fn==GL_GEQUAL || (!ref && (fn==GL_EQUAL || fn==GL_LEQUAL)) ||
                          (ref && (fn==GL_GREATER || fn==GL_NOTEQUAL));
        if (!passes || (mask && op!=GL_KEEP && op!=GL_ZERO && !(op==GL_REPLACE && !(st.stencilRef & mask))))
            return false;
    }
    return true;
}

bool hudSamplerNeedsStorage(const Draw &draw) {
    Texture *pending = s->pendingHudClear;
    for (int unit=0; unit<16; ++unit) {
        if (draw.textures[unit] == pending)
            return true;
        // The normal binding loop can reuse a previous binding if the requested texture has the wrong type.
        for (Texture *previous : s->left[unit])
            if (previous == pending) return true;
    }
    return false;
}
bool DrawIndexed(const Draw &draw) {
    @autoreleasepool {
        if (s->pendingHudClear && hudSamplerNeedsStorage(draw) && !realizeHudClear(s->pendingHudClear))
            return false;
        if (s->postScene) {
            Texture *target = s->wanted.color[0].texture;
            const DrawState &state = draw.state;
            const char *shader = draw.psName ? draw.psName : "";
            const bool query = target == s->postOutput && !state.colorMask && !state.depthWrite &&
                !state.stencil && s->activeQuery >= 0 && !strcmp(shader, "luminance_compare_ps20b");
            if (query && exposureRegion.mode && computeExposure(draw))
                return true;
            const bool smallFB = target && target->desc.label &&
                (!strcasecmp(target->desc.label, "_rt_SmallFB0") || !strcasecmp(target->desc.label, "_rt_SmallFB1"));
            const bool blur = smallFB && (!strcmp(shader, "downsample_nohdr_ps20b") || !strcmp(shader, "blurfilter_ps20b"));
            const int w = s->postScene->desc.width, h = s->postScene->desc.height;
            const bool fullViewport = !state.viewport[0] && !state.viewport[1] &&
                state.viewport[2] == w && state.viewport[3] == h && (!state.scissor ||
                (!state.scissorBox[0] && !state.scissorBox[1] && state.scissorBox[2] == w && state.scissorBox[3] == h));
            // The stock bloomadd program returns alpha 1, including when only RGB is written.
            const bool bloomAlphaPasses = !state.alphaTest || state.alphaFunction == GL_ALWAYS ||
                (state.alphaFunction == GL_GREATER && state.alphaRef < 1.f) ||
                (state.alphaFunction == GL_GEQUAL && state.alphaRef <= 1.f);
            if (target == s->postOutput && fullViewport && draw.material && !strcasecmp(draw.material, "dev/bloomadd") &&
                !strcmp(shader, "bloomadd_ps20b") && !s->wanted.srgb && !state.stencil && !state.depthWrite &&
                (!state.depthTest || state.depthFunction == GL_ALWAYS) && bloomAlphaPasses && !state.alphaToCoverage &&
                state.blend && state.blendSource == GL_ONE && state.blendDestination == GL_ONE &&
                state.blendEquation == GL_FUNC_ADD && (state.colorMask & 7) == 7) {
                Texture *snapshot = s->postScene, *output = s->postOutput;
                s->postScene = s->postOutput = nullptr;
                // In verification mode run the stock additive draw on a private copy of these exact inputs.
                Texture *reference = nullptr;
                if (s->auditComposite && s->auditedComposites < 3 && s->postComposites % 200 == 127) {
                    TextureDesc desc = output->desc;
                    desc.label = "Post composite reference";
                    reference = CreateTexture(desc);
                    if (reference) {
                        int rect[4] = {0,0,w,h};
                        Blit(snapshot,0,0,rect,reference,0,0,rect,false);
                        Targets saved = s->wanted, target = saved;
                        target.color[0].texture = reference;
                        SetTargets(target);
                        bool ok = DrawIndexed(draw);
                        SetTargets(saved);
                        if (!ok) { ReleaseTexture(reference); reference = nullptr; }
                    }
                }
                if (tryDirect)
                    beginDirect(output);
                s->compositeInput = snapshot;
                Draw composite = draw;
                composite.psName = "bloomadd_scene_ps20b";
                composite.state.blend = false;
                composite.state.alphaTest = false;
                composite.state.colorMask = 15;
                composite.pb = (state.colorMask & 8) != 0;
                bool encoded = DrawIndexed(composite);
                s->compositeInput = nullptr;
                if (reference) {
                    std::vector<uint8_t> a(size_t(w)*h*4), b(a.size());
                    if (encoded && ReadTexture(reference,0,0,a.data(),w*4,a.size()) &&
                        ReadTexture(output,0,0,b.data(),w*4,b.size())) {
                        unsigned rgb = 0, alpha = 0, worst = 0;
                        for (size_t p = 0; p < a.size(); p += 4) {
                            int d = std::max({abs(a[p]-b[p]),abs(a[p+1]-b[p+1]),abs(a[p+2]-b[p+2])});
                            rgb += d != 0;
                            alpha += a[p+3] != b[p+3];
                            worst = std::max(worst,unsigned(d));
                        }
                        ++s->auditedComposites;
                        StatsLine("Metal composite check: frame %u pixels %u RGB unequal %u alpha unequal %u worst RGB %u\n",
                                  s->presented,w*h,rgb,alpha,worst);
                    }
                    ReleaseTexture(reference);
                }
                if (encoded) {
                    ++s->postComposites;
                    return true;
                }
                s->postScene = snapshot;
                s->postOutput = output;
            }
            if (!query && !blur) {
                if (s->postFallbacks < 2)
                    StatsLine("Metal scene fallback: %s %s mask=%u depth=%d/%d/%u stencil=%d alpha=%d blend=%u/%u/%u srgb=%d viewport=%d active=%d\n",
                              shader, draw.material ? draw.material : "", state.colorMask, state.depthTest, state.depthWrite,
                              state.depthFunction, state.stencil, state.alphaTest, state.blendSource, state.blendDestination,
                              state.blendEquation, s->wanted.srgb, fullViewport, s->activeQuery);
                restorePostScene();
            }
        }
        if (s->folder.empty() || draw.indexCount <= 0)
            return false;
        if (!draw.vsName || !draw.psName || !draw.indices) {
            logDraw(draw, !draw.indices ? "a draw without indices" : "a draw without a program label");
            return false;
        }
        for (int i = 0; i < kVertexFields; ++i)
            if (draw.fields[i].format && ((draw.fields[i].offset | draw.fields[i].stride) & 3)) {
                logDraw(draw, "a vertex field that is not four-byte aligned");
                return false;
            }
        const bool onHud = activeHudSurface();
        const bool omit = onHud && drawKeepsUniformHud(draw);
        if (onHud && !omit) {
            s->hudDepth = nullptr;
            ++s->hudFallback;
        }
        DrawState hudState;
        if (omit) {
            hudState = draw.state;
            hudState.depthTest = hudState.depthWrite = hudState.stencil = false;
        }
        const DrawState &st = omit ? hudState : draw.state;
        const unsigned features = st.alphaTest && st.alphaFunction != GL_ALWAYS ? MetalModuleAlphaTest : 0;
        const unsigned vsFeatures = st.clipPlane ? MetalModuleClipPlane : 0;
        id<MTLLibrary> vs = library(draw.vsName, draw.vsStatic, draw.vsDynamic, vsFeatures);
        id<MTLLibrary> ps = library(draw.psName, draw.psStatic, draw.psDynamic, features);
        if (!vs || !ps) {
            ++s->skipped;
            return false;
        }
        s->passBy = draw.material ? draw.material : draw.psName;
        s->passBlend = st.blend;
        const Attachment requestedDepth = s->wanted.depth;
        if (omit) {
            s->wanted.depth = {};
            s->targetsChanged = true;
        }
        // Keep the panel on the same sRGB view it used with a depth attachment.
        if (omit && s->render && s->wanted.srgb != s->encoding.srgb && draw.state.depthTest &&
            isWinPanelDecoration(draw.material))
            endEncoders();
        const bool wantSrgb = s->wanted.srgb;
        if (!(st.colorMask & 15) ||
            (convertSrgb.GetBool() && !st.alphaToCoverage && (!st.blend || shaderCanBlend(st))))
            keepEncoding();
        const bool ready = beginPass();
        if (omit) {
            s->wanted.depth = requestedDepth;
            s->targetsChanged = true;
            if (ready) ++s->hudColourDraws;
        }
        if (!ready) {
            logDraw(draw, "a draw with no target");
            return false;
        }
        const unsigned srgb = st.colorMask & 15 ? srgbConversion(wantSrgb) : 0;
        PipelineKey key;
        memset(&key, 0, sizeof(key)); // compared with memcmp, padding included
        key.vs = (__bridge void *)vs;
        key.ps = (__bridge void *)ps;
        memcpy(key.formats, s->formats, sizeof(key.formats));
        key.depth = s->depthFormat;
        key.stencil = s->stencilFormat;
        key.samples = s->samples;
        key.alphaToCoverage = st.alphaToCoverage;
        key.blend = st.blend;
        if (st.blend) {
            key.source = blendFactor(st.blendSource);
            key.destination = blendFactor(st.blendDestination);
            key.operation = blendOperation(st.blendEquation);
        }
        key.mask = (st.colorMask & 1 ? MTLColorWriteMaskRed : 0) | (st.colorMask & 2 ? MTLColorWriteMaskGreen : 0) |
                   (st.colorMask & 4 ? MTLColorWriteMaskBlue : 0) | (st.colorMask & 8 ? MTLColorWriteMaskAlpha : 0);
        key.srgb = srgb;
        key.shaderBlend = srgb && st.blend;
        if (srgb) {
            ++s->srgbConverted;
            s->srgbBlended += st.blend;
        }
        auto pipelineFor = [&](const PipelineKey &k) -> const Pipeline & {
            auto found = s->pipelines.find(k);
            if (found == s->pipelines.end()) {
                Pipeline p = {};
                Warm::Pipe wanted;
                wanted.vs = {draw.vsName, draw.vsStatic, draw.vsDynamic, vsFeatures};
                wanted.ps = {draw.psName, draw.psStatic, draw.psDynamic, features};
                wanted.target = k;
                wanted.target.vs = wanted.target.ps = nullptr;
                bool ahead = false;
                if (warm) {
                    std::lock_guard<std::mutex> hold(warm->lock);
                    auto made = warm->pipes.find(wanted);
                    if (made != warm->pipes.end()) {
                        p = made->second;
                        warm->pipes.erase(made);
                        ahead = true;
                    } else {
                        warm->pipesDone.insert(wanted);
                    }
                }
                std::string error;
                const double start = CACurrentMediaTime();
                if (ahead) {
                    ++s->linksAhead;
                } else {
                    p.state = MetalModuleLink(s->device, vs, ps, p.textures, error, targetOf(k));
                    ++s->links;
                    s->linkTime += CACurrentMediaTime() - start;
                }
                // for the warm-up at the next start
                if (warm && p.state) {
                    std::lock_guard<std::mutex> hold(warm->lock);
                    if (warm->pipeList && warm->pipesListed.insert(wanted).second) {
                        fprintf(warm->pipeList, "%s\n", pipeText(wanted).c_str());
                        fflush(warm->pipeList);
                    }
                }
                if (useLog()) {
                    char line[640];
                    snprintf(line, sizeof(line), "SourceShaderPipeline: %.3f %.2f %s %s\n", CACurrentMediaTime(),
                             (CACurrentMediaTime() - start) * 1000, ahead ? "warm" : p.state ? "made" : "failed",
                             pipeText(wanted).c_str());
                    fputs(line, stderr);
                }
                if (!p.state)
                    Warning("Metal shader files %s/%d/%d + %s/%d/%d do not link: %s\n", draw.vsName, draw.vsStatic,
                            draw.vsDynamic, draw.psName, draw.psStatic, draw.psDynamic, error.c_str());
                p.shortVertexRegisters = usesRigidRegisters(wanted.vs);
                found = s->pipelines.emplace(k, p).first;
            }
            return found->second;
        };
        if (!s->bindings.pipeline || memcmp(&key, &s->bindings.key, sizeof(key))) {
            s->bindings.pipeline = &pipelineFor(key);
            memcpy(&s->bindings.key, &key, sizeof(key));
        }
        const Pipeline &pipeline = *s->bindings.pipeline;
        if (!pipeline.state) {
            ++s->skipped;
            return false;
        }
        id<MTLRenderCommandEncoder> e = s->render;
        // Textures the draw binds become what the unit keeps for later draws, by type.
        for (int unit = 0; unit < 16; ++unit)
            if (Texture *t = draw.textures[unit]) {
                s->left[unit][typeIndex(typeOf(t))] = t;
                t->lastSampler = draw.samplers[unit];
            }
        auto setImage = [&](unsigned slot, id<MTLTexture> image) {
            if (image && image == s->bindings.textures[slot])
                return;
            [e setFragmentTexture:image atIndex:slot];
            s->bindings.textures[slot] = image;
        };
        auto setSampler = [&](unsigned slot, id<MTLSamplerState> sampleState) {
            if (sampleState && sampleState == s->bindings.samplers[slot])
                return;
            [e setFragmentSamplerState:sampleState atIndex:slot];
            s->bindings.samplers[slot] = sampleState;
        };
        id<MTLTexture> traceView = nil;
        for (const auto &t : pipeline.textures) {
            if (s->compositeInput && t.index == 1) {
                setImage(1, s->compositeInput->texture);
                continue;
            }
            if (t.index >= 16) {
                logDraw(draw, "a sampler beyond stage 15");
                return false;
            }
            Texture *tex = draw.textures[t.index];
            const SamplerState *sampler = &draw.samplers[t.index];
            if (!tex || typeOf(tex) != t.type) {
                // OpenGL samples what an earlier draw left on this unit for this sampler's type.
                tex = s->left[t.index][typeIndex(t.type)];
                if (tex)
                    sampler = &tex->lastSampler;
            }
            if (t.depth && (!tex || !isDepth(tex->linear))) {
                logDraw(draw, "a shadow sampler without a depth texture");
                return false;
            }
            if (!tex) {
                setImage(t.index, blankTexture(t.type));
                if (!s->blankSampler)
                    s->blankSampler = [s->device
                        newSamplerStateWithDescriptor:[[[MTLSamplerDescriptor alloc] init] autorelease]];
                setSampler(t.index, s->blankSampler);
                continue;
            }
            id<MTLTexture> bound = t.depth ? tex->texture : sampledView(tex, sampler->srgb);
            if (!t.index) traceView = bound;
            setImage(t.index, bound);
            const unsigned u = t.index;
            if (!s->bindings.exact[u] || memcmp(&s->bindings.prior[u], sampler, sizeof(SamplerState))) {
                s->bindings.exact[u] = samplerState(*sampler);
                memcpy(&s->bindings.prior[u], sampler, sizeof(SamplerState));
            }
            setSampler(u, s->bindings.exact[u]);
        }
        Transient k = transient(sizeof(Constants), 256);
        Constants *c = (Constants *)k.cpu;
        if (pipeline.shortVertexRegisters) {
            memcpy(c->vc, draw.vc, 64 * sizeof(c->vc[0]));
        } else {
            memcpy(c->vc, draw.vc, sizeof(c->vc));
        }
        memcpy(c->pc, draw.pc, sizeof(c->pc));
        memcpy(c->vi, draw.vi, sizeof(c->vi));
        c->screen[0] = 1.0f / std::max(1, st.viewport[2]);
        c->screen[1] = 1.0f / std::max(1, st.viewport[3]);
        c->screen[2] = (float)st.viewport[2];
        c->screen[3] = (float)st.viewport[3];
        memcpy(c->clipPlane, st.clipPlaneEquation, sizeof(c->clipPlane));
        c->vb = draw.vb;
        c->pb = draw.pb;
        c->alphaFunc = st.alphaTest ? st.alphaFunction - GL_NEVER + 1 : 0;
        c->alphaRef = st.alphaRef;
        if (pipeline.state != s->bindings.bound) {
            [e setRenderPipelineState:pipeline.state];
            s->bindings.bound = pipeline.state;
        }
        if (!s->bindings.fixedValid || memcmp(&s->bindings.fixed, &st, sizeof(st))) {
            if (s->bindings.fixedValid) encodeDelta(st, s->bindings.fixed);
            else encodeFixed(st);
            memcpy(&s->bindings.fixed, &st, sizeof(st));
            s->bindings.fixedValid = true;
        }
        if (k.buffer && k.buffer == s->bindings.constants) {
            [e setVertexBufferOffset:k.offset atIndex:1];
            [e setFragmentBufferOffset:k.offset atIndex:0];
        } else {
            [e setVertexBuffer:k.buffer offset:k.offset atIndex:1];
            [e setFragmentBuffer:k.buffer offset:k.offset atIndex:0];
            s->bindings.constants = k.buffer;
        }
        for (int i = 0; i < kVertexStreams; ++i) {
            Buffer *b = draw.streams[i] ? draw.streams[i] : s->zeros;
            b->used = s->serial;
            if (!b->buffer || s->bindings.streams[i] != b->buffer) {
                [e setVertexBuffer:b->buffer offset:0 atIndex:2 + i];
                s->bindings.streams[i] = b->buffer;
            }
        }
        draw.indices->used = s->serial;
        if (!s->bindings.fieldsValid || memcmp(s->bindings.fields, draw.fields, sizeof(draw.fields))) {
            [e setVertexBytes:draw.fields length:sizeof(draw.fields) atIndex:6];
            memcpy(s->bindings.fields, draw.fields, sizeof(draw.fields));
            s->bindings.fieldsValid = true;
        }
        const MTLPrimitiveType type = draw.primitive == GL_TRIANGLE_STRIP ? MTLPrimitiveTypeTriangleStrip
                                      : draw.primitive == GL_LINES ? MTLPrimitiveTypeLine : MTLPrimitiveTypeTriangle;
        int px, py;
        if (pickPixel.GetString()[0] && sscanf(pickPixel.GetString(), "%d %d", &px, &py) == 2 && px >= 0 && py >= 0 &&
            px < s->targetWidth && py < s->targetHeight && s->picks.size() + 2 <= 512) {
            // Debug: the same draw twice more, into the one pixel only and writing nothing, counted by
            // visibility slots: once without the depth and stencil tests, once with them.
            PipelineKey silent = key;
            silent.mask = 0;
            const Pipeline &quiet = pipelineFor(silent);
            if (quiet.state) {
                [e setRenderPipelineState:quiet.state];
                for (int tested = 0; tested < 2; ++tested) {
                    DrawState p = st;
                    p.depthWrite = false;
                    p.stencilWriteMask = 0;
                    if (!tested)
                        p.depthTest = p.stencil = false;
                    encodeFixed(p);
                    [e setScissorRect:MTLScissorRect{(NSUInteger)px, (NSUInteger)py, 1, 1}];
                    const int slot = kPickBase + (int)s->picks.size();
                    ((uint64_t *)s->visibility.contents)[slot] = 0;
                    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:slot * 8];
                    [e drawIndexedPrimitives:type
                                  indexCount:draw.indexCount
                                   indexType:MTLIndexTypeUInt16
                                 indexBuffer:draw.indices->buffer
                           indexBufferOffset:draw.indexOffset
                               instanceCount:1
                                  baseVertex:draw.baseVertex
                                baseInstance:0];
                    char what[400];
                    snprintf(what, sizeof(what), "%s: %s vs %s/%d/%d ps %s/%d/%d target %dx%d blend %d depth %d 0x%x",
                             tested ? "tested" : "all", draw.material ? draw.material : "?",
                             draw.vsName, draw.vsStatic, draw.vsDynamic, draw.psName, draw.psStatic, draw.psDynamic,
                             s->targetWidth, s->targetHeight, st.blend, st.depthTest, st.depthFunction);
                    s->picks.push_back({what, slot});
                }
                if (s->activeQuery >= 0 && s->visibilityOn)
                    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:s->activeQuery * 8];
                else
                    [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:s->picks.back().slot * 8];
                [e setRenderPipelineState:pipeline.state];
                encodeFixed(st);
            }
        }
        [e drawIndexedPrimitives:type
                      indexCount:draw.indexCount
                       indexType:MTLIndexTypeUInt16
                     indexBuffer:draw.indices->buffer
               indexBufferOffset:draw.indexOffset
                   instanceCount:1
                      baseVertex:draw.baseVertex
                    baseInstance:0];
        ++s->draws;
        const char *traced = traceDraws.GetString();
        if (traced[0] && (!strcmp(traced, "*") || (draw.material && strcasestr(draw.material, traced)))) {
            char line[640];
            snprintf(line, sizeof(line),
                     "Metal trace %s: vs=%s/%d/%d ps=%s/%d/%d prim=0x%x blend=%d 0x%x 0x%x depth=%d 0x%x %d "
                     "stencil=%d mask=%x cull=%d bias=%g,%g viewport=%d,%d,%d,%d target=%dx%d fmt=%d srgb=%d tex0=%d swz=%d sampleSrgb=%d filter=%d/%d/%d features=%u view0=%d",
                     draw.material ? draw.material : "?", draw.vsName, draw.vsStatic, draw.vsDynamic, draw.psName,
                     draw.psStatic, draw.psDynamic, draw.primitive, st.blend, st.blendSource, st.blendDestination, st.depthTest,
                     st.depthFunction, st.depthWrite, st.stencil, st.colorMask, st.cull, st.biasFactor, st.biasUnits,
                     st.viewport[0], st.viewport[1], st.viewport[2], st.viewport[3], s->targetWidth, s->targetHeight,
                     (int)s->formats[0], (int)s->encoding.srgb, draw.textures[0] ? (int)draw.textures[0]->linear : -1,
                     draw.textures[0] ? (int)draw.textures[0]->desc.swizzle : -1, (int)draw.samplers[0].srgb,
                     draw.samplers[0].minFilter, draw.samplers[0].magFilter, draw.samplers[0].mipFilter, features, traceView ? int(traceView.pixelFormat) : 0);
            if (reportOnce(line))
                Msg("%s\n", line);
        }
        return true;
    }
}

void Clear(bool color, const float rgba[4], bool depth, float z, bool stencil, unsigned value, const int *rect) {
    s->bindings = {};
    @autoreleasepool {
        if (s->postScene)
            restorePostScene();
        if (!color && depth && stencil && !rect && z == 1.f && value == 0 && s->activeQuery < 0 &&
            activeHudSurface() && s->render && !s->encoding.depth.texture &&
            s->encoding.color[0].texture == s->directOutput) {
            if (s->pendingHudClear && s->pendingHudClear != s->hudDepth) {
                if (!realizeHudClear(s->pendingHudClear)) return;
            }
            s->pendingHudClear = s->hudDepth;
            ++s->hudClears;
            return;
        }
        // Any nonstandard operation on the active HUD target resumes the actual attachments.
        if (activeHudSurface()) s->hudDepth = nullptr;
        s->passBy = rect ? "a clear of a rectangle" : "a clear";
        const bool wantSrgb = s->wanted.srgb;
        if (!color || convertSrgb.GetBool())
            keepEncoding();
        auto &whole = s->wholeClear;
        whole = {};
        if (!rect && clearByLoad.GetBool()) {
            whole = {true, color, depth, stencil, false, {rgba[0], rgba[1], rgba[2], rgba[3]}, z, value};
        }
        // The scene's own clear (gl_clear): black, with depth and stencil, on the target the scene is drawn to. The engine turns
        // sRGB writing off for it, and a pass opened like that made the draws of the scene write sRGB in their shaders,
        // 0.2 ms per frame. Open it in the format those draws want. Black has the same bytes in both.
        if (whole.wanted && color && depth && stencil && !rgba[0] && !rgba[1] && !rgba[2] && z == 1.f && convertSrgb.GetBool() &&
            !s->wanted.srgb && fullHudSurface(s->wanted)) {
            const Texture *scene = s->wanted.color[0].texture;
            if (scene != s->directOutput && scene->srgb == MTLPixelFormatBGRA8Unorm_sRGB && scene->desc.label &&
                !strcasecmp(scene->desc.label, "InternalRT0") &&
                (!s->render || memcmp(&s->wanted, &s->encoding, sizeof(Targets)))) {
                s->wanted.srgb = s->targetsChanged = true;
                s->passBy = "the scene's black clear";
            }
        }
        const bool begun = beginPass();
        const bool byLoad = whole.cleared;
        whole = {};
        if (!begun)
            return;
        if (byLoad) {
            ++s->clearsByLoad;
            return;
        }
        const bool hasColor = s->formats[0] != MTLPixelFormatInvalid;
        color = color && hasColor;
        depth = depth && s->depthFormat != MTLPixelFormatInvalid;
        stencil = stencil && s->stencilFormat != MTLPixelFormatInvalid;
        if (!color && !depth && !stencil)
            return;
        auto key = std::make_tuple((unsigned)s->formats[0], (unsigned)s->formats[1], (unsigned)s->depthFormat,
                                   (unsigned)s->stencilFormat, s->samples, color, false);
        id<MTLRenderPipelineState> &pipeline = s->clears[key];
        if (!pipeline) {
            MTLRenderPipelineDescriptor *d = [[[MTLRenderPipelineDescriptor alloc] init] autorelease];
            d.vertexFunction = [[s->utility newFunctionWithName:@"clearVS"] autorelease];
            d.fragmentFunction = [[s->utility newFunctionWithName:@"clearPS"] autorelease];
            for (int i = 0; i < 4; ++i) {
                d.colorAttachments[i].pixelFormat = s->formats[i];
                d.colorAttachments[i].writeMask = color && i == 0 ? MTLColorWriteMaskAll : MTLColorWriteMaskNone;
            }
            d.depthAttachmentPixelFormat = s->depthFormat;
            d.stencilAttachmentPixelFormat = s->stencilFormat;
            d.rasterSampleCount = s->samples;
            NSError *error = nil;
            pipeline = [s->device newRenderPipelineStateWithDescriptor:d error:&error];
            if (!pipeline) {
                Warning("Metal: clear pipeline: %s\n", error.localizedDescription.UTF8String);
                return;
            }
        }
        DrawState st = {};
        st.viewport[2] = s->targetWidth;
        st.viewport[3] = s->targetHeight;
        st.depthRange[1] = 1;
        st.depthTest = depth;
        st.depthFunction = GL_ALWAYS;
        st.depthWrite = depth;
        st.stencil = stencil;
        st.stencilFunction[0] = st.stencilFunction[1] = GL_ALWAYS;
        for (int f = 0; f < 2; ++f) {
            st.stencilFail[f] = st.stencilDepthFail[f] = GL_KEEP;
            st.stencilPass[f] = GL_REPLACE;
        }
        st.stencilRef = value;
        st.stencilReadMask = st.stencilWriteMask = 0xff;
        if (rect) {
            st.scissor = true;
            memcpy(st.scissorBox, rect, sizeof(st.scissorBox));
        }
        st.polygonMode = GL_FILL;
        id<MTLRenderCommandEncoder> e = s->render;
        [e setRenderPipelineState:pipeline];
        encodeFixed(st);
        const float zc[4] = {z, 0, 0, 0};
        [e setVertexBytes:zc length:sizeof(zc) atIndex:0];
        // in a pass whose view encodes otherwise than the clear wants (keepEncoding): the color the view turns into
        // the wanted bytes
        float c[4] = {rgba[0], rgba[1], rgba[2], rgba[3]};
        if (const unsigned srgb = color ? srgbConversion(wantSrgb) : 0)
            for (int i = 0; i < 3; ++i) {
                const float x = std::min(std::max(c[i], 0.0f), 1.0f);
                c[i] = srgb == 1 ? (x <= 0.0031308f ? 12.92f * x : 1.055f * powf(x, 1 / 2.4f) - 0.055f)
                                 : (x <= 0.04045f ? x / 12.92f : powf((x + 0.055f) / 1.055f, 2.4f));
            }
        [e setFragmentBytes:c length:4 * sizeof(float) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
}

extern "C" __attribute__((visibility("default"))) void SourceMetalPostSnapshot(bool enabled) {
    postSnapshotRequested = enabled;
}
extern "C" void SourceMetalDiscardSwap(bool enabled) {
    discardSwap.store(enabled);
}

void Blit(Texture *src, int srcFace, int srcMip, const int sr[4], Texture *dst, int dstFace, int dstMip, const int dr[4],
          bool linear) {
    @autoreleasepool {
        if (!strcmp(traceDraws.GetString(), "*") || tracingPasses())
            Msg("Metal trace blit %s (%dx%d fmt %d) %d,%d %dx%d -> %s (%dx%d fmt %d) %d,%d %dx%d\n",
                src ? src->desc.label ? src->desc.label : "?" : "null", src ? src->desc.width : 0, src ? src->desc.height : 0,
                src ? (int)src->linear : 0, sr[0], sr[1], sr[2], sr[3], dst ? dst->desc.label ? dst->desc.label : "?" : "null",
                dst ? dst->desc.width : 0, dst ? dst->desc.height : 0, dst ? (int)dst->linear : 0, dr[0], dr[1], dr[2], dr[3]);
        if (!src || !dst)
            return;
        if (s->postScene)
            restorePostScene();
        if (!realizeHudClear(src) || !realizeHudClear(dst)) return;
        if (postSnapshotRequested && src->desc.label && dst->desc.label &&
            !strcasecmp(src->desc.label, "InternalRT0") && !strcasecmp(dst->desc.label, "_rt_FullFrameFB") &&
            src->linear == MTLPixelFormatBGRA8Unorm && src->linear == dst->linear && src->srgb == dst->srgb &&
            !src->msaa && !dst->msaa && src->texture.sampleCount == 1 && dst->texture.sampleCount == 1 &&
            src->texture.textureType == MTLTextureType2D && dst->texture.textureType == MTLTextureType2D &&
            src->texture.mipmapLevelCount == 1 && dst->texture.mipmapLevelCount == 1 &&
            src->texture.usage == dst->texture.usage && !srcFace && !dstFace && !srcMip && !dstMip &&
            !sr[0] && !sr[1] && !memcmp(sr, dr, 4 * sizeof(int)) && sr[2] == src->desc.width &&
            sr[3] == src->desc.height && sr[2] == dst->desc.width && sr[3] == dst->desc.height) {
            endEncoders();
            std::swap(src->texture, dst->texture);
            for (int i = 0; i < 2; ++i) {
                std::swap(src->target[i], dst->target[i]);
                if (src->desc.swizzle == dst->desc.swizzle && src->baseLevel == dst->baseLevel && src->levels == dst->levels)
                    std::swap(src->sampled[i], dst->sampled[i]);
                else {
                    retire(src->sampled[i]);
                    retire(dst->sampled[i]);
                    src->sampled[i] = dst->sampled[i] = nil;
                }
            }
            s->postOutput = src;
            s->postScene = dst;
            s->auditComposite = false;
            ++s->postRotations;
            return;
        }
        if (sr[2] == dr[2] && sr[3] == dr[3] && src->linear == dst->linear && !src->msaa) {
            [blitEncoder() copyFromTexture:src->texture
                               sourceSlice:srcFace
                               sourceLevel:srcMip
                              sourceOrigin:MTLOriginMake(sr[0], sr[1], 0)
                                sourceSize:MTLSizeMake(sr[2], sr[3], 1)
                                 toTexture:dst->texture
                          destinationSlice:dstFace
                          destinationLevel:dstMip
                         destinationOrigin:MTLOriginMake(dr[0], dr[1], 0)];
            return;
        }
        if (isDepth(dst->linear) || isDepth(src->linear)) {
            if (reportOnce("depth blit"))
                Warning("Metal: a scaled or converting copy between depth textures is not done yet\n");
            return;
        }
        if (s->render)
            s->endWhy = 5;
        endEncoders();
        id<MTLRenderPipelineState> &pipeline = s->copies[(unsigned)dst->linear];
        if (!pipeline) {
            MTLRenderPipelineDescriptor *d = [[[MTLRenderPipelineDescriptor alloc] init] autorelease];
            d.vertexFunction = [[s->utility newFunctionWithName:@"fullVS"] autorelease];
            d.fragmentFunction = [[s->utility newFunctionWithName:@"copyPS"] autorelease];
            d.colorAttachments[0].pixelFormat = dst->linear;
            NSError *error = nil;
            pipeline = [s->device newRenderPipelineStateWithDescriptor:d error:&error];
            if (!pipeline) {
                Warning("Metal: copy pipeline: %s\n", error.localizedDescription.UTF8String);
                return;
            }
        }
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = dst->texture;
        pass.colorAttachments[0].slice = dstFace;
        pass.colorAttachments[0].level = dstMip;
        pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> e = [commands() renderCommandEncoderWithDescriptor:pass];
        int sw, sh;
        TextureSize(src, srcMip, sw, sh);
        const float r[4] = {(float)sr[0] / sw, (float)sr[1] / sh, (float)sr[2] / sw, (float)sr[3] / sh};
        [e setRenderPipelineState:pipeline];
        [e setViewport:MTLViewport{(double)dr[0], (double)dr[1], (double)dr[2], (double)dr[3], 0, 1}];
        [e setVertexBytes:r length:sizeof(r) atIndex:0];
        id<MTLTexture> view = src->texture;
        if (src->texture.textureType != MTLTextureType2D)
            view = [[src->texture newTextureViewWithPixelFormat:src->linear
                                                    textureType:MTLTextureType2D
                                                         levels:NSMakeRange(srcMip, 1)
                                                         slices:NSMakeRange(srcFace, 1)] autorelease];
        [e setFragmentTexture:view atIndex:0];
        MTLSamplerDescriptor *sd = [[[MTLSamplerDescriptor alloc] init] autorelease];
        sd.minFilter = sd.magFilter = linear ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
        sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
        sd.lodMinClamp = sd.lodMaxClamp = view == src->texture ? srcMip : 0;
        [e setFragmentSamplerState:[[s->device newSamplerStateWithDescriptor:sd] autorelease] atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        s->targetsChanged = true;
    }
}

namespace {
bool attachWindow(SDL_Window *window) {
#ifdef SOURCE_SDL3
    NSWindow *ns = (NSWindow *)SDL_GetPointerProperty(SDL_GetWindowProperties(window), SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, NULL);
    if (!ns) return false;
#else
    SDL_SysWMinfo info = {};
    SDL_VERSION(&info.version);
    if (!SDL_GetWindowWMInfo(window, &info) || info.subsystem != SDL_SYSWM_COCOA)
        return false;
    NSWindow *ns = info.info.cocoa.window;
#endif
    __block ToGLMetalView *view = s->view;
    __block CAMetalLayer *layer = s->layer;
    id<MTLDevice> device = s->device;
    void (^attach)(void) = ^{
      NSView *host = ns.contentView;
      if (view && view.superview == host)
          return;
      [view removeFromSuperview];
      [view release];
      view = [[ToGLMetalView alloc] initWithFrame:host.bounds];
      view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
      layer = [CAMetalLayer layer];
      layer.device = device;
      layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
      layer.opaque = YES;
      layer.framebufferOnly = !tryDirect;
      layer.maximumDrawableCount = 3;
      view.wantsLayer = YES;
      view.layer = layer;
      [host addSubview:view positioned:NSWindowAbove relativeTo:nil];
    };
    if ([NSThread isMainThread])
        attach();
    else
        dispatch_sync(dispatch_get_main_queue(), attach);
    s->view = view;
    s->layer = layer;
    return layer != nil;
}
} // namespace

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
// the screen's refreshes without vsync, for mat_metal_stats, from a display link on the window's
// screen: without vsync a frame's presentedTime is when it was drawn, not a refresh.
static CVReturn displayLinkTick(CVDisplayLinkRef, const CVTimeStamp *now, const CVTimeStamp *, CVOptionFlags,
                                CVOptionFlags *, void *context) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom)
        mach_timebase_info(&tb);
    ScreenTimes *screen = (ScreenTimes *)context;
    const double t = (double)now->hostTime * tb.numer / tb.denom * 1e-9;
    const double period = now->videoTimeScale > 0 && now->videoRefreshPeriod > 0
                              ? (double)now->videoRefreshPeriod / now->videoTimeScale
                              : 0;
    std::lock_guard<std::mutex> hold(screen->lock);
    if (period > 0)
        screen->linkPeriod = period;
    // The callbacks come up to 2 ms either side of the refresh: follow them slowly on a grid of the period.
    const double grid = screen->linkPeriod;
    if (screen->linkVblank > 0 && grid > 0 && t - screen->linkVblank < 1) {
        const double predicted = screen->linkVblank + floor((t - screen->linkVblank) / grid + 0.5) * grid;
        const double error = t - predicted;
        screen->linkVblank = fabs(error) < grid * 0.3 ? predicted + error * 0.05 : t;
    } else {
        screen->linkVblank = t;
    }
    return kCVReturnSuccess;
}

// The width in pixels of the panel of a display: its mode that macOS marks native (0: none found).
static size_t panelPixelWidth(uint32_t display) {
    if (!display)
        return 0;
    const void *keys[] = {kCGDisplayShowDuplicateLowResolutionModes};
    const void *values[] = {kCFBooleanTrue};
    CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 1, &kCFTypeDictionaryKeyCallBacks,
                                                 &kCFTypeDictionaryValueCallBacks);
    CFArrayRef all = CGDisplayCopyAllDisplayModes(display, options);
    if (options)
        CFRelease(options);
    size_t width = 0;
    for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(all, i);
        if (CGDisplayModeGetIOFlags(mode) & kDisplayModeNativeFlag)
            width = std::max(width, CGDisplayModeGetPixelWidth(mode));
    }
    if (all)
        CFRelease(all);
    return width;
}

// Starts the display link on the window's screen (again when the window moved to another screen), or stops it.
static void stopDisplayLink(ScreenTimes *screen) {
    if (!screen->link)
        return;
    CVDisplayLinkStop(screen->link);
    CVDisplayLinkRelease(screen->link);
    screen->link = nullptr;
    std::lock_guard<std::mutex> hold(screen->lock);
    screen->linkVblank = 0;
}

static void updateDisplayLink(NSView *view, bool want) {
    if (!view)
        return;
    ScreenTimes *screen = s->screen;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (screen->closed)
          return;
      const uint32_t display = [view.window.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
      if (!want || display != screen->linkDisplay)
          stopDisplayLink(screen);
      if (want && !screen->link && display &&
          CVDisplayLinkCreateWithCGDisplay(display, &screen->link) == kCVReturnSuccess) {
          screen->linkDisplay = display;
          CVDisplayLinkSetOutputCallback(screen->link, displayLinkTick, screen);
          CVDisplayLinkStart(screen->link);
      }
    });
}
#pragma clang diagnostic pop

// mat_metal_sync 2, frames shown the way OpenGL with a swap interval of 0 shows them: each finished frame
// becomes the contents of a layer of our own (an IOSurface), and the window server takes the newest at each refresh,
// so a frame never queues behind another one as drawables do with display sync on, and there is no kernel cost of
// display sync off. Four surfaces: the newest set, the ones the window server may still be reading, one to draw.
bool presentSurface(Texture *back, int dw, int dh) {
    if (!s->surfaceLayer) {
        if (!s->surfaceAsked) {
            s->surfaceAsked = true;
            // A view of its own above the window's Metal view, which is hidden meanwhile: the window server then
            // composites one layer, not ours over the last drawable.
            ToGLMetalView *metal = s->view;
            ScreenTimes *screen = s->screen;
            dispatch_async(dispatch_get_main_queue(), ^{
              if (screen->closed)
                  return;
              NSView *host = metal.superview;
              ToGLMetalView *view = [[ToGLMetalView alloc] initWithFrame:host.bounds];
              view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
              CALayer *layer = [CALayer layer];
              layer.opaque = YES;
              layer.contentsGravity = kCAGravityResize;
              view.layer = layer;
              view.wantsLayer = YES;
              [host addSubview:view positioned:NSWindowAbove relativeTo:metal];
              metal.hidden = YES;
              s->surfaceView = view;
              s->surfaceLayer = layer;
            });
            s->surfaceVisible = true;
        }
        return false;
    }
    if (s->surfaceW != dw || s->surfaceH != dh) {
        for (State::Surface &f : s->surfaces) {
            if (f.busy.load())
                return false; // a frame still on its way: change the size after it
        }
        for (State::Surface &f : s->surfaces) {
            [f.texture release];
            f.texture = nil;
            if (f.surface)
                CFRelease(f.surface);
            f.surface = nullptr;
            NSDictionary *props = @{
                (id)kIOSurfaceWidth : @(dw),
                (id)kIOSurfaceHeight : @(dh),
                (id)kIOSurfaceBytesPerElement : @4,
                (id)kIOSurfaceBytesPerRow : @(IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, (size_t)dw * 4)),
                (id)kIOSurfacePixelFormat : @((uint32_t)'BGRA'),
            };
            f.surface = IOSurfaceCreate((CFDictionaryRef)props);
            if (!f.surface)
                return false;
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                          width:dw
                                                                                         height:dh
                                                                                      mipmapped:NO];
            td.usage = MTLTextureUsageRenderTarget;
            td.storageMode = MTLStorageModeShared;
            f.texture = [s->device newTextureWithDescriptor:td iosurface:f.surface plane:0];
        }
        s->surfaceW = dw;
        s->surfaceH = dh;
        s->surfaceIcc = 0;
        s->surfaceNewest = -1;
    }
    {
        // Tagged with the screen's own color profile, so the window server shows the values as they are, as
        // it does the drawables of the window's layer, which has no color space (no color matching).
        std::lock_guard<std::mutex> hold(s->screen->lock);
        if (s->screen->icc && s->surfaceIcc != s->screen->iccVersion) {
            for (State::Surface &f : s->surfaces)
                IOSurfaceSetValue(f.surface, kIOSurfaceColorSpace, s->screen->icc);
            s->surfaceIcc = s->screen->iccVersion;
        }
    }
    int pick = -1;
    for (int i = 1; i <= 4 && pick < 0; i++) {
        const int k = (s->surfaceDrawn + i) % 4;
        State::Surface &f = s->surfaces[k];
        if (f.texture && !f.busy.load() && k != s->surfaceNewest.load() && !IOSurfaceIsInUse(f.surface))
            pick = k;
    }
    if (pick < 0) {
        ++s->surfaceFull;
        return false;
    }
    s->surfaceDrawn = pick;
    State::Surface &f = s->surfaces[pick];
    f.busy.store(true);
    if (s->render)
        s->endWhy = 6;
    endEncoders();
    const int bw = (int)back->texture.width, bh = (int)back->texture.height;
    int fx = 0, fy = 0, fw = dw, fh = dh;
    {
        const float sx = (float)dw / bw, sy = (float)dh / bh;
        if (fabsf(sx - sy) > 0.01f * std::max(sx, sy)) {
            const float scale = std::min(sx, sy);
            fw = (int)(bw * scale + 0.5f);
            fh = (int)(bh * scale + 0.5f);
            fx = (dw - fw) / 2;
            fy = (dh - fh) / 2;
        }
    }
    const bool bars = fw != dw || fh != dh;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = f.texture;
    pass.colorAttachments[0].loadAction = bars ? MTLLoadActionClear : MTLLoadActionDontCare;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [commands() renderCommandEncoderWithDescriptor:pass];
    if (bars)
        [e setViewport:(MTLViewport){(double)fx, (double)fy, (double)fw, (double)fh, 0, 1}];
    const float r[4] = {0, 0, 1, 1};
    [e setRenderPipelineState:s->presentPipeline];
    [e setVertexBytes:r length:sizeof(r) atIndex:0];
    [e setFragmentTexture:back->texture atIndex:0];
    MTLSamplerDescriptor *sd = [[[MTLSamplerDescriptor alloc] init] autorelease];
    const bool scaled = fw != bw || fh != bh;
    sd.minFilter = sd.magFilter = scaled ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
    [e setFragmentSamplerState:[[s->device newSamplerStateWithDescriptor:sd] autorelease] atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    CALayer *layer = s->surfaceLayer;
    IOSurfaceRef surface = f.surface;
    std::atomic<bool> *busy = &f.busy;
    std::atomic<int> *newest = &s->surfaceNewest;
    const int index = pick;
    [commands() addCompletedHandler:^(id<MTLCommandBuffer>) {
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      layer.contents = (id)surface;
      [CATransaction commit];
      newest->store(index);
      busy->store(false);
    }];
    ++s->shown;
    s->lastShown = CACurrentMediaTime();
    return true;
}

// mat_metal_sync 3. With display sync on, a drawable handed to the screen waits in a queue: one handed
// over while another still waits is shown a refresh after it, so frames came 2 refreshes after their present and a
// quarter of the refreshes at a 60 fps cap got no new frame (mat_metal_sync 1). Here the game draws each finished
// picture into a texture of its own, and a thread of our own hands the newest one to the screen once a refresh, as
// late as still makes that refresh: no queue, and the newest frame, as the window server takes the newest picture
// of an OpenGL window. How late is learned from the frames: a frame that misses its refresh moves the hand-over
// 1 ms earlier; 120 frames that make theirs move it 0.25 ms later.
static void sleepUntil(double t) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom)
        mach_timebase_info(&tb);
    const double now = CACurrentMediaTime();
    if (t <= now)
        return;
    mach_wait_until(mach_absolute_time() + (uint64_t)((t - now) * 1e9 * tb.denom / tb.numer));
}

static void slotLoop() {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    unsigned shownGen = 0;
    while (s && s->slotRun.load()) {
        @autoreleasepool {
            ScreenTimes *screen = s->screen;
            double vblank, period, lead;
            {
                std::lock_guard<std::mutex> hold(screen->lock);
                vblank = screen->vblank;
                period = screen->period > 0 ? screen->period : screen->refresh;
                lead = screen->slotLead;
            }
            double now = CACurrentMediaTime(), target = 0;
            if (vblank > 0 && period > 0 && now - vblank < 2) {
                // the first refresh a frame handed over now can still make, and the hand-over for it
                target = vblank + ceil((now + lead - vblank) / period) * period;
                sleepUntil(target - lead);
            } else {
                sleepUntil(now + 0.002); // no refresh to time by yet: hand over what is new
            }
            int k = -1;
            double frameStart = 0;
            {
                std::lock_guard<std::mutex> hold(s->readyLock);
                for (int i = 0; i < 3; i++) {
                    if (s->ready[i].state == 2 && s->ready[i].gen > shownGen) {
                        k = i;
                        s->ready[i].state = 3;
                        shownGen = s->ready[i].gen;
                        frameStart = s->ready[i].frameStart;
                    }
                }
            }
            if (k < 0)
                continue; // nothing new: the screen keeps the last frame
            State::Ready *r = &s->ready[k];
            id<CAMetalDrawable> drawable = [s->layer nextDrawable];
            if (!drawable || (int)drawable.texture.width != s->readyW || (int)drawable.texture.height != s->readyH) {
                std::lock_guard<std::mutex> hold(s->readyLock);
                r->state = 0;
                continue;
            }
            id<MTLCommandBuffer> cb = [s->slotQueue commandBuffer];
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = drawable.texture;
            pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:pass];
            const float rect[4] = {0, 0, 1, 1};
            [e setRenderPipelineState:s->presentPipeline];
            [e setVertexBytes:rect length:sizeof(rect) atIndex:0];
            [e setFragmentTexture:r->texture atIndex:0];
            [e setFragmentSamplerState:s->slotSampler atIndex:0];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [e endEncoding];
            const double handedOver = CACurrentMediaTime();
            [drawable addPresentedHandler:^(id<MTLDrawable> shown) {
              const double t = shown.presentedTime;
              std::lock_guard<std::mutex> hold(screen->lock);
              if (t <= 0) {
                  ++screen->never;
                  return;
              }
              ++screen->onScreen;
              if (frameStart > 0 && t > frameStart && t - frameStart < 1) {
                  const double latency = t - frameStart;
                  screen->latencyMin = screen->timed ? std::min(screen->latencyMin, latency) : latency;
                  screen->latencyMax = std::max(screen->latencyMax, latency);
                  screen->latencySum += latency;
                  screen->latencySquares += latency * latency;
                  screen->presentSum += t - handedOver;
                  ++screen->timed;
              }
              const double R = screen->period > 0 ? screen->period : screen->refresh;
              if (screen->last > 0) {
                  const double gap = t - screen->last;
                  screen->longest = std::max(screen->longest, gap);
                  const long refreshes = lround(gap / R);
                  if (refreshes > 1)
                      screen->missed += (unsigned)(refreshes - 1);
                  if (refreshes >= 1 && refreshes <= 4) {
                      const double measured = gap / refreshes;
                      if (fabs(measured - screen->refresh) < screen->refresh * 0.05)
                          screen->period = (screen->period > 0 ? screen->period : screen->refresh) * 0.98 + measured * 0.02;
                  }
              }
              screen->last = t;
              screen->vblank = t;
              if (target > 0) {
                  if (t - target > R * 0.5) {
                      // it missed the refresh it was handed over for
                      screen->slotLead = std::min(screen->slotLead + 0.001, R * 3);
                      screen->slotHold = 600;
                      screen->slotOk = 0;
                      ++screen->slotMissed;
                  } else if (screen->slotHold > 0) {
                      --screen->slotHold;
                  } else if (++screen->slotOk >= 120) {
                      screen->slotOk = 0;
                      screen->slotLead = std::max(screen->slotLead - 0.00025, 0.002);
                  }
              }
            }];
            [cb presentDrawable:drawable];
            std::mutex *lock = &s->readyLock;
            [cb addCompletedHandler:^(id<MTLCommandBuffer>) {
              std::lock_guard<std::mutex> hold(*lock);
              if (r->state == 3)
                  r->state = 0;
            }];
            [cb commit];
        }
    }
}

// Ends slotLoop's thread (within a refresh) and waits for its last hand-over on the GPU, whose handler uses the
// device's textures.
static void stopSlots() {
    if (!s->slotThread.joinable())
        return;
    s->slotRun.store(false);
    s->slotThread.join();
    id<MTLCommandBuffer> last = [s->slotQueue commandBuffer];
    [last commit];
    [last waitUntilCompleted];
}

// The game's side of mat_metal_sync 3: draw the finished frame into a free texture of the window's size; when the
// GPU is done it is the newest, for slotLoop to show.
bool presentReady(Texture *back, int dw, int dh, double frameStart) {
    if (!s->slotQueue) {
        s->slotQueue = [s->device newCommandQueue];
        MTLSamplerDescriptor *sd = [[[MTLSamplerDescriptor alloc] init] autorelease];
        sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterNearest;
        s->slotSampler = [s->device newSamplerStateWithDescriptor:sd];
        std::lock_guard<std::mutex> hold(s->screen->lock);
        s->screen->slotLead = s->screen->refresh + 0.006;
    }
    if (!s->slotThread.joinable()) {
        s->slotRun.store(true);
        s->slotThread = std::thread(slotLoop);
    }
    int k = -1;
    {
        std::lock_guard<std::mutex> hold(s->readyLock);
        if (s->readyW != dw || s->readyH != dh) {
            for (State::Ready &r : s->ready)
                if (r.state == 1 || r.state == 3)
                    return false; // a frame still on its way: change the size after it
            for (State::Ready &r : s->ready) {
                [r.texture release];
                MTLTextureDescriptor *td =
                    [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                      width:dw
                                                                     height:dh
                                                                  mipmapped:NO];
                td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
                td.storageMode = MTLStorageModePrivate;
                r.texture = [s->device newTextureWithDescriptor:td];
                r.state = 0;
            }
            s->readyW = dw;
            s->readyH = dh;
        }
        for (int i = 0; i < 3 && k < 0; i++)
            if (s->ready[i].state == 0)
                k = i;
        if (k < 0) {
            ++s->surfaceFull;
            return false;
        }
        s->ready[k].state = 1;
        s->ready[k].frameStart = frameStart;
    }
    State::Ready *r = &s->ready[k];
    if (s->render)
        s->endWhy = 6;
    endEncoders();
    const int bw = (int)back->texture.width, bh = (int)back->texture.height;
    int fx = 0, fy = 0, fw = dw, fh = dh;
    {
        const float sx = (float)dw / bw, sy = (float)dh / bh;
        if (fabsf(sx - sy) > 0.01f * std::max(sx, sy)) {
            const float scale = std::min(sx, sy);
            fw = (int)(bw * scale + 0.5f);
            fh = (int)(bh * scale + 0.5f);
            fx = (dw - fw) / 2;
            fy = (dh - fh) / 2;
        }
    }
    const bool bars = fw != dw || fh != dh;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = r->texture;
    pass.colorAttachments[0].loadAction = bars ? MTLLoadActionClear : MTLLoadActionDontCare;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [commands() renderCommandEncoderWithDescriptor:pass];
    if (bars)
        [e setViewport:(MTLViewport){(double)fx, (double)fy, (double)fw, (double)fh, 0, 1}];
    const float rect[4] = {0, 0, 1, 1};
    [e setRenderPipelineState:s->presentPipeline];
    [e setVertexBytes:rect length:sizeof(rect) atIndex:0];
    [e setFragmentTexture:back->texture atIndex:0];
    MTLSamplerDescriptor *sd = [[[MTLSamplerDescriptor alloc] init] autorelease];
    const bool scaled = fw != bw || fh != bh;
    sd.minFilter = sd.magFilter = scaled ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
    [e setFragmentSamplerState:[[s->device newSamplerStateWithDescriptor:sd] autorelease] atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    std::mutex *lock = &s->readyLock;
    unsigned *gen = &s->readyGen;
    State::Ready *all = s->ready;
    [commands() addCompletedHandler:^(id<MTLCommandBuffer>) {
      std::lock_guard<std::mutex> hold(*lock);
      for (int i = 0; i < 3; i++)
          if (all[i].state == 2)
              all[i].state = 0; // an older frame not shown: the newest replaces it
      r->state = 2;
      r->gen = ++*gen;
    }];
    ++s->shown;
    s->lastShown = CACurrentMediaTime();
    return true;
}

void Present(Texture *back, void *window, bool vsync) {
    @autoreleasepool {
        if (s->postScene)
            restorePostScene();
        s->picks.clear();
        if (!realizeHudClear(back)) return;
        SDL_Window *sdl = (SDL_Window *)window;
        if (s->directDrawable && (back != s->directOutput || !sdl || SDL_GetWindowID(sdl) != s->windowID))
            finishDirect(true);
        if (!back || !sdl) {
            submit(false);
            return;
        }
        static const bool offscreen = getenv("CSS_METAL_OFFSCREEN") && *getenv("CSS_METAL_OFFSCREEN") == '1';
        if (offscreen) {
            static id activity = [[[NSProcessInfo processInfo]
                beginActivityWithOptions:NSActivityUserInitiated | NSActivityLatencyCritical
                                  reason:@"Metal coverage run"] retain]; // no App Nap for a hidden window
            (void)activity;
            dispatch_semaphore_t frames = s->frames;
            dispatch_semaphore_wait(frames, DISPATCH_TIME_FOREVER);
            [commands() addCompletedHandler:^(id<MTLCommandBuffer>) {
              dispatch_semaphore_signal(frames);
            }];
            submit(false);
            ++s->presented;
            const double now = CACurrentMediaTime();
            const float every = screenStats.GetFloat();
            if (every > 0 && now - s->lastReport >= every) {
                if (s->lastReport > 0)
                    StatsLine("Metal offscreen: %.1f s, %u frames (%.1f fps); %u shader files compiled in %.0f ms (%u more "
                              "loaded, compiled ahead), %u pipelines made in %.0f ms (%u more made ahead); %u textures %.0f MB, "
                              "device total %.0f MB\n", now - s->lastReport, s->presented - s->reportFrames,
                              (s->presented - s->reportFrames) / (now - s->lastReport), s->compiles,
                              s->compileTime * 1000, s->loads, s->links, s->linkTime * 1000, s->linksAhead,
                              s->textureCount,
                              s->textureBytes / 1048576.0, s->device.currentAllocatedSize / 1048576.0);
                s->compiles = s->links = s->loads = s->linksAhead = 0;
                s->compileTime = s->linkTime = 0;
                s->lastReport = now;
                s->reportFrames = s->presented;
            }
            return;
        }
        const uint32_t windowID = SDL_GetWindowID(sdl);
        if (!s->view || s->windowID != windowID) {
            if (!attachWindow(sdl)) {
                submit(false);
                return;
            }
            s->windowID = windowID;
        }
        if (!s->presentPipeline) {
            MTLRenderPipelineDescriptor *d = [[[MTLRenderPipelineDescriptor alloc] init] autorelease];
            d.vertexFunction = [[s->utility newFunctionWithName:@"fullVS"] autorelease];
            d.fragmentFunction = [[s->utility newFunctionWithName:@"presentPS"] autorelease];
            d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
            NSError *error = nil;
            s->presentPipeline = [s->device newRenderPipelineStateWithDescriptor:d error:&error];
            if (!s->presentPipeline)
                Warning("Metal: present pipeline: %s\n", error.localizedDescription.UTF8String);
        }
        int dw = 0, dh = 0;
#ifdef SOURCE_SDL3
        SDL_GetWindowSizeInPixels(sdl, &dw, &dh);
#else
        SDL_GL_GetDrawableSize(sdl, &dw, &dh);
#endif
        if (SDL_GetWindowFlags(sdl) & SDL_WINDOW_FULLSCREEN) {
            double scale;
            {
                std::lock_guard<std::mutex> hold(s->screen->lock);
                scale = s->screen->panelScale;
            }
            int ww = 0, wh = 0;
            SDL_GetWindowSize(sdl, &ww, &wh);
            const int nw = (int)lround(ww * scale), nh = (int)lround(wh * scale);
            if (scale > 0 && nw > 0 && nh > 0 && nw < dw) {
                dw = nw;
                dh = std::min(nh, dh);
            }
            // TEST (2026-12-10, mat_metal_drawable_game): the kernel's cost of a swap with display sync off follows the
            // drawable's size (metal-renderer.md); a game running below the panel's size can hand over less.
            const int gw = (int)back->texture.width, gh = (int)back->texture.height;
            if (drawableGame.GetBool() && gw > 0 && gh > 0 && gw < dw && gh < dh &&
                llabs((long long)gw * dh - (long long)gh * dw) * 100 < (long long)gw * dh) {
                dw = gw;
                dh = gh;
            }
        }
        if (dw > 0 && dh > 0 && s->presentPipeline) {
            if (s->layer.drawableSize.width != dw || s->layer.drawableSize.height != dh)
                s->layer.drawableSize = CGSizeMake(dw, dh);
            const bool layerSync = vsync || syncScreen.GetBool();
            if (s->layer.displaySyncEnabled != layerSync)
                s->layer.displaySyncEnabled = layerSync;
            // Without vsync the game draws as fast as it can, as OpenGL with a swap interval of 0 does:
            // when every drawable is still waiting for the screen, this frame is not shown, instead of
            // waiting in nextDrawable (47% of the render thread's time in a timedemo). One of the three
            // drawables is on the screen. After 50 ms a frame is shown anyway, in case a count is lost.
            // Only while frames come faster than the screen shows them: at a frame cap no faster than
            // the screen (fps_max 60 on a 60 Hz screen) this dropped 3 to 4 finished frames a second
            // on cs_office, each a refresh without a new picture.
            const double now = CACurrentMediaTime();
            const double frameStart = FrameStartBeingPresented();
            if (s->lastPresent > 0 && now - s->lastPresent < 0.25)
                s->presentGap = s->presentGap > 0 ? s->presentGap * 0.9 + (now - s->lastPresent) * 0.1
                                                  : now - s->lastPresent;
            s->lastPresent = now;
            if (now - s->refreshAsked > 5) {
                // the refresh rate of the window's screen, read on the main thread as AppKit wants
                s->refreshAsked = now;
                updateDisplayLink(s->view, !vsync && screenStats.GetFloat() > 0); // follows the window to another screen
                ScreenTimes *screen = s->screen;
                NSView *view = s->view;
                dispatch_async(dispatch_get_main_queue(), ^{
                  const NSInteger hz = view.window.screen.maximumFramesPerSecond;
                  if (hz > 0) {
                      std::lock_guard<std::mutex> hold(screen->lock);
                      screen->refresh = 1.0 / hz;
                  }
                  NSScreen *on = view.window.screen;
                  const double points = on.frame.size.width;
                  const size_t panel = panelPixelWidth([on.deviceDescription[@"NSScreenNumber"] unsignedIntValue]);
                  if (points > 0 && panel > 0) {
                      std::lock_guard<std::mutex> hold(screen->lock);
                      screen->panelScale = panel / points;
                  }
                  if (CGColorSpaceRef space = on.colorSpace.CGColorSpace) {
                      CFDataRef icc = CGColorSpaceCopyICCData(space);
                      std::lock_guard<std::mutex> hold(screen->lock);
                      if (icc && (!screen->icc || !CFEqual(icc, screen->icc))) {
                          if (screen->icc)
                              CFRelease(screen->icc);
                          screen->icc = icc;
                          ++screen->iccVersion;
                          icc = nullptr;
                      }
                      if (icc)
                          CFRelease(icc);
                  }
                });
            }
            double refresh, target = 0;
            {
                std::lock_guard<std::mutex> hold(s->screen->lock);
                refresh = s->screen->refresh;
                s->screen->vsync = vsync;
                // the refresh this frame was started for (SourceMetalFrameDue)
                for (const ScreenTimes::Release &r : s->screen->released)
                    if (frameStart > 0 && fabs(r.start - frameStart) < 0.002)
                        target = r.target;
            }
            const int linkWanted = !vsync && screenStats.GetFloat() > 0;
            if (linkWanted != s->linkWanted) {
                s->linkWanted = linkWanted;
                updateDisplayLink(s->view, linkWanted);
            }
            const bool faster = s->presentGap > 0 && s->presentGap < refresh * 0.9;
            const bool surfaceMode = !vsync && syncScreen.GetInt() == 2;
            const bool slotMode = !vsync && syncScreen.GetInt() == 3;
            s->directEligible = tryDirect && !vsync && syncScreen.GetInt() == 0 &&
                (SDL_GetWindowFlags(sdl) & SDL_WINDOW_FULLSCREEN) && !s->ahead &&
                back->desc.width == dw && back->desc.height == dh && discardSwap.load();
            if (!slotMode)
                stopSlots();
            if (s->surfaceView && surfaceMode != s->surfaceVisible) {
                // mat_metal_sync switched: show the surfaces' view or the window's Metal view
                s->surfaceVisible = surfaceMode;
                ToGLMetalView *metal = s->view, *surfaces = s->surfaceView;
                dispatch_async(dispatch_get_main_queue(), ^{
                  surfaces.hidden = !surfaceMode;
                  metal.hidden = surfaceMode;
                });
            }
            const bool direct = s->directDrawable && s->directEligible;
            id<CAMetalDrawable> drawable = direct ? [[s->directDrawable retain] autorelease] : nil;
            if (s->directDrawable)
                finishDirect(!direct);
            if (s->ahead) {
                // taken after the last present (mat_metal_ahead), unless the window has changed size since
                if (vsync && (int)s->ahead.texture.width == dw && (int)s->ahead.texture.height == dh)
                    drawable = [s->ahead autorelease];
                else
                    [s->ahead release];
                s->ahead = nil;
            }
            if (!drawable && !surfaceMode && !slotMode && (vsync || (!faster && !dropCapped.GetBool()) || s->screen->drawablesWaiting.load() < 2 ||
                              now - s->lastShown > 0.05))
                drawable = [s->layer nextDrawable];
            if (drawable) {
                s->lastShown = now;
                ++s->shown;
                ScreenTimes *screen = s->screen;
                screen->drawablesWaiting.fetch_add(1);
                const double handedOver = CACurrentMediaTime();
                [drawable addPresentedHandler:^(id<MTLDrawable> shownDrawable) {
                  screen->drawablesWaiting.fetch_sub(1);
                  screen->returned.notify_one();
                  const double t = shownDrawable.presentedTime;
                  std::lock_guard<std::mutex> hold(screen->lock);
                  if (t <= 0) {
                      ++screen->never; // replaced by a later frame before it reached the screen
                      return;
                  }
                  ++screen->onScreen;
                  if (frameStart > 0 && t > frameStart && t - frameStart < 1) {
                      const double latency = t - frameStart;
                      screen->latencyMin = screen->timed ? std::min(screen->latencyMin, latency) : latency;
                      screen->latencyMax = std::max(screen->latencyMax, latency);
                      screen->latencySum += latency;
                      screen->latencySquares += latency * latency;
                      screen->presentSum += t - handedOver;
                      ++screen->timed;
                  }
                  if (screen->last > 0) {
                      const double gap = t - screen->last;
                      screen->longest = std::max(screen->longest, gap);
                      const long refreshes = lround(gap / screen->refresh);
                      if (refreshes > 1)
                          screen->missed += (unsigned)(refreshes - 1);
                      // the time between refreshes, from frames a few refreshes apart
                      const double period = screen->period > 0 ? screen->period : screen->refresh;
                      if (refreshes >= 1 && refreshes <= 4) {
                          const double measured = gap / refreshes;
                          if (fabs(measured - screen->refresh) < screen->refresh * 0.05)
                              screen->period = period * 0.98 + measured * 0.02;
                      }
                  }
                  if (fabs(screen->period - screen->refresh) > screen->refresh * 0.05)
                      screen->period = screen->refresh; // the screen changed
                  // Without vsync (mat_metal_stats): on the display link's refreshes, how many got no new frame,
                  // and how many frames came in a refresh that already had one (each shown for less than one).
                  if (!screen->vsync && screen->linkVblank > 0 && screen->linkPeriod > 0 && screen->last > 0) {
                      const double g = screen->linkVblank, P = screen->linkPeriod;
                      const long steps = (long)floor((t - g) / P) - (long)floor((screen->last - g) / P);
                      if (steps == 0)
                          ++screen->gridDoubled;
                      else if (steps > 1)
                          screen->gridSkipped += (unsigned)(steps - 1);
                      const double phase = (t - g) / P - floor((t - g) / P);
                      screen->tearCos += cos(2 * M_PI * phase);
                      screen->tearSin += sin(2 * M_PI * phase);
                      ++screen->tears;
                  }
                  // Pacing with vsync (SourceMetalFrameDue). A frame reaches the screen a refresh after the
                  // refresh it was timed for if it is done on the GPU by a deadline before that refresh. The lead
                  // keeps the third least time from done to the refresh in 60 frames 2 ms over the deadline. A
                  // frame that misses its refresh while done in time by the estimate moves the deadline earlier;
                  // one done late starts the next frames up to 2 ms earlier.
                  double ready = 0;
                  for (const ScreenTimes::ReadyAt &r : screen->readyLog)
                      if (target > 0 && r.target == target)
                          ready = r.ready;
                  if (screen->pacing && screen->vsync && target > 0) {
                      const double R = screen->period > 0 ? screen->period : screen->refresh;
                      const double late = t - target - R;
                      const double slack = target - (ready > 0 ? ready : handedOver);
                      ++screen->paced;
                      if (late > R * 0.5) {
                          // it missed its refresh, which got no new frame
                          ++screen->pacedMissed;
                          if (slack < screen->deadline + 0.002)
                              screen->lead += std::min(screen->deadline + 0.003 - slack, 0.002);
                          else
                              screen->deadline = std::min(screen->deadline + 0.0005, R * 0.75);
                          screen->holdUntil = screen->paced + 120;
                          screen->slackCount = 0;
                      } else {
                          screen->slacks[screen->slackCount] = slack;
                          if (++screen->slackCount >= 60) {
                              double slacks[60];
                              std::copy(screen->slacks, screen->slacks + 60, slacks);
                              std::sort(slacks, slacks + 60);
                              screen->reportSlack = slacks[2];
                              const double want = screen->deadline + 0.002;
                              if (slacks[2] < want)
                                  screen->lead += std::min(want - slacks[2], 0.002);
                              else if (screen->paced >= screen->holdUntil && slacks[2] > want + 0.001)
                                  screen->lead -= std::min((slacks[2] - want) * 0.5, 0.003);
                              screen->deadline = std::max(screen->deadline - 0.0001, 0.001);
                              screen->slackCount = 0;
                          }
                      }
                      screen->lead = std::min(std::max(screen->lead, 0.003), R * 3);
                  }
                  screen->last = t;
                  screen->vblank = t;
                  screen->log[screen->logCount++ % 32] = {frameStart, handedOver, target, ready, t};
                }];
                if (s->render)
                    s->endWhy = 6;
                endEncoders();
                // a picture of another shape than the window (a 16:9 size fullscreen on a 16:10 screen)
                // is shown whole, centered, with black bars, as a monitor's aspect scaling shows it; never stretched.
                // The same rule as the OpenGL present and the mouse (SourceFitPicture, appframework/sdlmgr.cpp).
                const int bw = (int)back->texture.width, bh = (int)back->texture.height;
                int fx = 0, fy = 0, fw = dw, fh = dh;
                {
                    const float sx = (float)dw / bw, sy = (float)dh / bh;
                    if (fabsf(sx - sy) > 0.01f * std::max(sx, sy)) {
                        const float scale = std::min(sx, sy);
                        fw = (int)(bw * scale + 0.5f);
                        fh = (int)(bh * scale + 0.5f);
                        fx = (dw - fw) / 2;
                        fy = (dh - fh) / 2;
                    }
                }
                const bool bars = fw != dw || fh != dh;
                {
                    // to game.log once per change of sizes
                    static int seen[6] = {};
                    const int now[6] = {bw, bh, dw, dh, fw, fh};
                    if (memcmp(seen, now, sizeof(now)) != 0) {
                        memcpy(seen, now, sizeof(now));
                        fprintf(stderr, "Source picture: %dx%d game in a %dx%d window: %dx%d at %d,%d%s\n", bw, bh,
                                dw, dh, fw, fh, fx, fy, bars ? ", black bars" : "");
                    }
                }
                if (direct) {
                    ++s->directPresented;
                } else {
                MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
                pass.colorAttachments[0].texture = drawable.texture;
                pass.colorAttachments[0].loadAction = bars ? MTLLoadActionClear : MTLLoadActionDontCare;
                pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
                pass.colorAttachments[0].storeAction = MTLStoreActionStore;
                id<MTLRenderCommandEncoder> e = [commands() renderCommandEncoderWithDescriptor:pass];
                if (bars)
                    [e setViewport:(MTLViewport){(double)fx, (double)fy, (double)fw, (double)fh, 0, 1}];
                const float r[4] = {0, 0, 1, 1};
                [e setRenderPipelineState:s->presentPipeline];
                [e setVertexBytes:r length:sizeof(r) atIndex:0];
                [e setFragmentTexture:back->texture atIndex:0];
                MTLSamplerDescriptor *sd = [[[MTLSamplerDescriptor alloc] init] autorelease];
                const bool scaled = fw != bw || fh != bh;
                sd.minFilter = sd.magFilter = scaled ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
                [e setFragmentSamplerState:[[s->device newSamplerStateWithDescriptor:sd] autorelease] atIndex:0];
                [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                [e endEncoding];
                }
                [commands() presentDrawable:drawable];
                if (target > 0) {
                    // when the GPU finished the frame, for the pacing in the presented handler
                    [commands() addCompletedHandler:^(id<MTLCommandBuffer> done) {
                      const double ready = done.GPUEndTime;
                      if (ready <= 0)
                          return;
                      std::lock_guard<std::mutex> hold(screen->lock);
                      screen->readyLog[screen->readyLogCount++ % 8] = {target, ready};
                    }];
                }
            } else if (surfaceMode) {
                presentSurface(back, dw, dh);
            } else if (slotMode) {
                presentReady(back, dw, dh, frameStart);
            }
        }
        // Two frames in flight: wait for the one before the last before recording another.
        if (s->directDrawable)
            finishDirect(true);
        dispatch_semaphore_t frames = s->frames;
        dispatch_semaphore_wait(frames, DISPATCH_TIME_FOREVER);
        [commands() addCompletedHandler:^(id<MTLCommandBuffer>) {
          dispatch_semaphore_signal(frames);
        }];
        submit(false);
        ++s->presented;
        // mat_metal_ahead: wait for the next frame's buffer now, before the engine reads the input for that frame
        if (vsync && takeAhead.GetBool() && s->layer && !s->ahead)
            s->ahead = [[s->layer nextDrawable] retain];
        const float every = screenStats.GetFloat();
        const double now = CACurrentMediaTime();
        if (every <= 0) {
            s->lastReport = 0;
        } else if (!s->lastReport) {
            // the refresh rate of the window's screen, read on the main thread as AppKit wants
            ScreenTimes *screen = s->screen;
            NSView *view = s->view;
            dispatch_async(dispatch_get_main_queue(), ^{
              const NSInteger hz = view.window.screen.maximumFramesPerSecond;
              if (hz > 0) {
                  std::lock_guard<std::mutex> hold(screen->lock);
                  screen->refresh = 1.0 / hz;
              }
            });
            s->lastReport = now;
            s->reportFrames = s->presented;
            s->reportShown = s->shown;
            s->compiles = s->links = s->loads = s->linksAhead = 0;
            s->compileTime = s->linkTime = 0;
            std::lock_guard<std::mutex> hold(screen->lock);
            screen->onScreen = screen->never = screen->missed = 0;
            screen->longest = 0;
            screen->latencySum = screen->latencyMin = screen->latencyMax = screen->presentSum = 0;
            screen->latencySquares = 0;
            screen->timed = 0;
            screen->pacedMissed = 0;
        } else if (now - s->lastReport >= every) {
            ScreenTimes *screen = s->screen;
            unsigned onScreen, never, missed, timed, pacedMissed, gridSkipped, gridDoubled, tears;
            double latencySquares, longest, refresh, latencySum, latencyMin, latencyMax, presentSum, lead, period, cap,
                slack, deadline, tearCos, tearSin;
            int interval;
            bool pacing, linked;
            {
                std::lock_guard<std::mutex> hold(screen->lock);
                onScreen = screen->onScreen;
                never = screen->never;
                missed = screen->missed;
                longest = screen->longest;
                refresh = screen->refresh;
                timed = screen->timed;
                latencySum = screen->latencySum;
                latencySquares = screen->latencySquares;
                latencyMin = screen->latencyMin;
                latencyMax = screen->latencyMax;
                presentSum = screen->presentSum;
                pacedMissed = screen->pacedMissed;
                lead = screen->lead;
                period = screen->period;
                pacing = screen->pacing;
                slack = screen->reportSlack;
                deadline = screen->deadline;
                cap = screen->cap;
                interval = screen->interval;
                gridSkipped = screen->gridSkipped;
                gridDoubled = screen->gridDoubled;
                linked = !screen->vsync && screen->linkVblank > 0;
                screen->gridSkipped = screen->gridDoubled = 0;
                tearCos = screen->tearCos;
                tearSin = screen->tearSin;
                tears = screen->tears;
                screen->tearCos = screen->tearSin = 0;
                screen->tears = 0;
                screen->pacedMissed = 0;
                screen->onScreen = screen->never = screen->missed = 0;
                screen->longest = 0;
                screen->latencySum = screen->latencyMin = screen->latencyMax = screen->presentSum = 0;
                screen->latencySquares = 0;
                screen->timed = 0;
            }
            if (paceLog.GetBool()) {
                ScreenTimes::Shown frames[32];
                unsigned count;
                {
                    std::lock_guard<std::mutex> hold(screen->lock);
                    count = std::min(screen->logCount, 32u);
                    for (unsigned i = 0; i < count; i++)
                        frames[i] = screen->log[(screen->logCount - count + i) % 32];
                }
                const double base = count ? frames[0].t : 0;
                for (unsigned i = 0; i < count; i++)
                    StatsLine("Metal frame: start %+.1f, present %+.1f, GPU done %+.1f, timed for %+.1f, on the screen %+.1f ms\n",
                        frames[i].start > 0 ? (frames[i].start - base) * 1000 : 0, (frames[i].handed - base) * 1000,
                        frames[i].ready > 0 ? (frames[i].ready - base) * 1000 : 0,
                        frames[i].target > 0 ? (frames[i].target - base) * 1000 : 0, (frames[i].t - base) * 1000);
            }
            if (pacing)
                StatsLine("Metal pacing: a frame every %d refresh(es) of %.3f ms (cap %.1f ms), each started %.1f ms before "
                    "its refresh; least time from done to the refresh %.1f ms (third of 60), deadline %.1f ms; %u "
                    "refreshes missed\n",
                    interval, period * 1000, cap * 1000, lead * 1000, slack * 1000, deadline * 1000, pacedMissed);
            if (linked) {
                // the tear line: its mean height, how concentrated it is, and its spread in time (circular statistics)
                const double length = tears ? sqrt(tearCos * tearCos + tearSin * tearSin) / tears : 0;
                double height = atan2(tearSin, tearCos) / (2 * M_PI);
                if (height < 0)
                    height += 1;
                const double spread = length > 0 ? sqrt(-2 * log(std::min(length, 1.0))) / (2 * M_PI) * refresh : 0;
                StatsLine("Metal refreshes (display link): %u without a new frame, %u frames in a refresh that already had "
                    "one; tear line at %.0f%% of the screen's height on average, concentration %.2f (1: always at one "
                    "height, 0: anywhere), spread %.1f ms of the %.1f ms refresh, over %u frames\n",
                    gridSkipped, gridDoubled, height * 100, length, spread * 1000, refresh * 1000, tears);
            }
            if (timed)
                StatsLine("Metal latency: from the start of a frame to the screen %.1f ms on average (%.1f to %.1f), "
                    "spread (standard deviation) %.1f ms, from its present to the screen %.1f ms, over %u frames\n",
                    latencySum / timed * 1000, latencyMin * 1000, latencyMax * 1000,
                    sqrt(std::max(latencySquares / timed - (latencySum / timed) * (latencySum / timed), 0.0)) * 1000,
                    presentSum / timed * 1000, timed);
            const unsigned frames = s->presented - s->reportFrames, handed = s->shown - s->reportShown;
            StatsLine("Metal screen: %.1f s, %u frames (%.1f fps), %u not shown (every drawable waiting), %u handed over "
                "but replaced before the screen, %u on the screen, %u refreshes of %.1f ms without a new frame, "
                "longest %.1f ms between two; %u shader files compiled in %.0f ms (%u more loaded, compiled ahead), "
                "%u pipelines made in %.0f ms (%u more made ahead)\n",
                now - s->lastReport, frames, frames / (now - s->lastReport), frames - handed, never, onScreen, missed,
                refresh * 1000, longest * 1000, s->compiles, s->compileTime * 1000, s->loads, s->links,
                s->linkTime * 1000, s->linksAhead);
            size_t chunkBytes = 0;
            for (const Chunk &c : s->chunks)
                chunkBytes += c.buffer.length;
            for (const Chunk &c : s->freeChunks)
                chunkBytes += c.buffer.length;
            StatsLine("Metal direct: %u presented, %u copied back, discard=%d eligible=%d\n",
                      s->directPresented,s->directCopybacks,int(discardSwap.load()),s->directEligible);
            StatsLine("Metal exposure: %u computed, %u checked, %u unequal, largest difference %u samples\n",
                      s->exposureQueries, s->exposureChecks, s->exposureDifferences, s->worstExposureDifference);
            StatsLine("Metal uniform HUD: colourDraws=%u deferred=%u realized=%u superseded=%u fallback=%u\n",
                      s->hudColourDraws,s->hudClears,s->hudRealized,s->hudSuperseded,s->hudFallback);
            StatsLine("Metal scene snapshots: %u exchanged, %u composited, %u restored\n",
                      s->postRotations, s->postComposites, s->postFallbacks);
            StatsLine("Metal memory: %u textures %.0f MB, %u buffers %.0f MB, %.0f MB for streamed vertices and "
                      "constants, %zu objects waiting to be freed, device total %.0f MB; made since the last report: "
                      "%u buffers again (%.0f MB), %u chunks (%.0f MB), %u textures; %u render passes (%u at least 1920 wide, %.1f GB loaded "
                      "and stored), %u copy passes, %u command buffers, %u waits for the GPU; passes began after: sRGB writing switched %u, "
                      "other targets %u, a copy pass %u, a submit %u, a new target cleared %u, a target freed %u, a rectangle "
                      "copy %u, the present %u, other %u; draws writing sRGB in the shader %u (%u of them blending "
                      "there); clears done by load actions %u\n",
                      s->textureCount, s->textureBytes / 1048576.0, s->bufferCount, s->bufferBytes / 1048576.0,
                      chunkBytes / 1048576.0, s->dying.size(), s->device.currentAllocatedSize / 1048576.0,
                      s->renames, s->renameBytes / 1048576.0, s->newChunks,
                      s->newChunkBytes / 1048576.0, s->newTextures, s->passes, s->bigPasses,
                      s->passBytes / 1e9, s->blits, s->commits, s->waits, s->passWhy[8], s->passWhy[7],
                      s->passWhy[1],
                      s->passWhy[2], s->passWhy[3], s->passWhy[4], s->passWhy[5], s->passWhy[6], s->passWhy[0],
                      s->srgbConverted, s->srgbBlended, s->clearsByLoad);
            memset(s->passWhy, 0, sizeof(s->passWhy));
            s->srgbConverted = s->srgbBlended = 0;
            s->clearsByLoad = 0;
            s->passes = s->blits = s->commits = s->waits = 0;
            s->bigPasses = 0;
            s->passBytes = 0;
            s->renames = s->newChunks = s->newTextures = 0;
            s->renameBytes = s->newChunkBytes = 0;
            s->compiles = s->links = s->loads = s->linksAhead = 0;
            s->compileTime = s->linkTime = 0;
            s->lastReport = now;
            s->reportFrames = s->presented;
            s->reportShown = s->shown;
        }
    }
}

extern "C" __attribute__((visibility("default"))) double SourceMetalFrameDue(double capFrameTime) {
    if (!s || !s->screen)
        return -1;
    ScreenTimes *screen = s->screen;
    std::lock_guard<std::mutex> hold(screen->lock);
    const double now = CACurrentMediaTime();
    const double period = screen->period > 0 ? screen->period : screen->refresh;
    screen->cap = capFrameTime;
    // On a matching 120 Hz display, advance the deadline by a whole frame
    // instead of accumulating the error of each sleep. Reset after stalls.
    constexpr double interval = 1.0 / 120;
    if (!screen->vsync && fabs(capFrameTime - interval) < 0.000001 &&
        fabs(screen->refresh - interval) < 0.0001 && screen->last > 0 && now - screen->last < 0.2) {
        double due = screen->nextWake;
        if (due <= 0 || due < now - 2 * capFrameTime || due > now + 1.1 * capFrameTime)
            due = now;
        if (due > now)
            return due;
        screen->nextWake = std::max(due, now - capFrameTime) + capFrameTime;
        return 0;
    }
    screen->nextWake = 0;
    // only while frames reach the screen, to time them by
    if (!paceFrames.GetBool() || !screen->vsync || screen->vblank <= 0 || now - screen->vblank > 0.5) {
        screen->pacing = false;
        screen->planned = screen->lastPlanned = 0;
        return -1;
    }
    if (!screen->pacing) {
        screen->pacing = true;
        screen->slackCount = 0;
    }
    screen->interval = capFrameTime > period * 1.5 ? (int)lround(capFrameTime / period) : 1;
    if (screen->planned <= 0) {
        // the first refresh this frame can start in time for, and the interval after the last frame's
        const double vblank = screen->vblank;
        double target = vblank + ceil((now + screen->lead - vblank) / period - 0.05) * period;
        if (screen->lastPlanned > 0)
            target = std::max(target, vblank + floor((screen->lastPlanned + screen->interval * period - vblank) /
                                                     period + 0.5) * period);
        screen->planned = target;
    }
    const double due = screen->planned - screen->lead;
    if (due > now + 0.0002)
        return due;
    screen->released[screen->releaseCount++ % 8] = {now, screen->planned};
    screen->lastPlanned = screen->planned;
    screen->planned = 0;
    return 0;
}

// whether the material system should draw on the main thread (materialsystem/cmaterialsystem.cpp,
// found with dlsym): while frames are paced with vsync and the next frame's buffer is taken after a present,
// both of which time the frame from when the main thread starts it.
extern "C" __attribute__((visibility("default"))) bool SourceMetalSingleThread() {
    if (!s || !s->screen || !takeAhead.GetBool())
        return false;
    std::lock_guard<std::mutex> hold(s->screen->lock);
    return s->screen->vsync;
}

int BeginQuery() {
    if (s->freeSlots.empty())
        return -1;
    const int slot = s->freeSlots.back();
    s->exposureMode[slot] = 0;
    s->freeSlots.pop_back();
    ((uint64_t *)s->visibility.contents)[slot] = 0;
    s->activeQuery = slot;
    if (s->render) {
        [s->render setVisibilityResultMode:MTLVisibilityResultModeCounting offset:slot * 8];
        s->visibilityOn = true;
    }
    return slot;
}

void EndQuery(int slot) {
    exposureRegion = {};
    if (slot < 0)
        return;
    // Off at the query's own place: in a pass that counts, "off at 0" makes the GPU clear slot 0, also when
    // an earlier pass has counted there (the glow of a lamp went out every fourth frame).
    if (s->render && s->visibilityOn)
        [s->render setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:slot * 8];
    s->visibilityOn = false;
    s->activeQuery = -1;
    s->slotSerial[slot] = s->serial;
}

bool QueryDone(int slot, uint64_t serial) {
    (void)slot;
    return s->completed.load() >= serial;
}

uint32_t QueryResult(int slot) {
    if (slot < 0)
        return 1;
    const uint64_t v = ((const uint64_t *)s->visibility.contents)[slot];
    if (s->exposureMode[slot]) {
        uint32_t count = ((const uint32_t *)s->exposureResults.contents)[slot];
        if (s->exposureMode[slot] == 2)
            return count;
        unsigned difference = unsigned(v > count ? v - count : count - v);
        ++s->exposureChecks;
        s->exposureDifferences += difference != 0;
        s->worstExposureDifference = std::max(s->worstExposureDifference, difference);
        s->exposureMode[slot] = 0;
    }
    return v > 0xffffffffu ? 0xffffffffu : (uint32_t)v;
}

void ReleaseQuery(int slot) {
    if (slot >= 0)
        s->freeSlots.push_back(slot);
}

void Flush() {
    submit(false);
}

void Finish() {
    submit(true);
}

} // namespace mtl
