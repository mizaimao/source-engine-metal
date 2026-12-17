//========= Metal device for ToGL ==============================================================
//
// The Metal half of the Direct3D 9 device that ToGL emulates. ToGL's D3D layer (dxabstract.cpp)
// and its context classes (mtlcontext.cpp) keep the game's state exactly as they do for OpenGL;
// this file is the narrow interface through which they hand that state to Metal. It uses only
// plain C++ types, so the Source headers and the Objective-C headers never meet in one file.
//
// Values passed through here are OpenGL enums (GL_LEQUAL, GL_SRC_ALPHA, ...) and Direct3D
// numbers, as ToGL holds them; mtlbackend.mm turns them into Metal's.
//
//==============================================================================================
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace mtl {

// MTLSamplerDescriptor.maxAnisotropy accepts values from 1 through 16.
constexpr unsigned kMaxAnisotropy = 16;

// Texture storage. Each is one Metal pixel format; mtlcontext.cpp picks it from the Direct3D format
// and converts texels where no Metal format holds them as Direct3D lays them out.
enum Format {
	kFormatNone,
	kFormatBGRA8,			// A8R8G8B8, X8R8G8B8 (swizzled to alpha 1), Q8W8V8U8, and converted 16- and 24-bit formats
	kFormatR8,				// L8 (swizzled to r r r 1)
	kFormatRG8,				// A8L8 (swizzled to r r r g)
	kFormatA8,				// A8
	kFormatBC1,				// DXT1 (swizzled to alpha 1: OpenGL's RGB DXT1)
	kFormatBC2,				// DXT3
	kFormatBC3,				// DXT5
	kFormatRGBA16F,
	kFormatRGBA16,
	kFormatRGBA32F,
	kFormatR32F,
	kFormatDepth16,
	kFormatDepth32F,		// D24X8
	kFormatDepth32FStencil8,// D24S8
	kFormatCount
};
enum Swizzle { kSwizzleNone, kSwizzleOpaque, kSwizzleLuminance, kSwizzleLuminanceAlpha };
enum TextureType { kTexture2D, kTextureCube, kTexture3D };

struct TextureDesc {
	TextureType type;
	Format format;
	Swizzle swizzle;
	int width, height, depth, mips, samples;
	bool renderTarget;
	bool srgbView;			// the format has an sRGB twin that samplers and targets may view it as
	const char *label;
};
struct Texture;				// id<MTLTexture> plus its views
struct Buffer;				// id<MTLBuffer>

bool Init();				// device, queue, present pipeline; false: no Metal
void Shutdown();
const char *DeviceName();
uint64_t CurrentSerial();	// the command buffer being recorded; completed ones are <= CompletedSerial()
uint64_t CompletedSerial();

Texture *CreateTexture( const TextureDesc &desc );
void ReleaseTexture( Texture *texture );		// freed once the GPU is done with it
// Writes texels of one slice (a cube face or a 2D image) at one mip level, in command order: draws
// recorded before see the old texels, draws after see these. Rows in Direct3D order. `bytes` is how
// much of `data` the region covers: a region that starts inside a larger image ends before that
// image does.
void UploadTexture( Texture *texture, int face, int mip, int x, int y, int z, int width, int height, int depth,
					const void *data, size_t rowBytes, size_t imageBytes, size_t bytes );
// Copies a mip level back after every recorded command has run. Returns false on failure.
bool ReadTexture( Texture *texture, int face, int mip, void *data, size_t rowBytes, size_t imageBytes );
void TextureSize( Texture *texture, int mip, int &width, int &height );

Buffer *CreateBuffer( size_t length );
void ReleaseBuffer( Buffer *buffer );
void *BufferContents( Buffer *buffer );
size_t BufferLength( Buffer *buffer );
// Direct3D lock semantics. Discard: new storage if the GPU may still read the old. No-overwrite:
// the caller writes only bytes no recorded draw reads, so the storage is kept. Neither: new storage
// holding the old bytes if the GPU may still read them. Returns the address of byte 0.
void *LockBuffer( Buffer *buffer, bool discard, bool noOverwrite );
// Restricts sampling to mip levels base .. base + count - 1, as OpenGL's base and max level do.
void SetTextureLevels( Texture *texture, int base, int count );

// One attachment of a render target set.
struct Attachment {
	Texture *texture;
	int face, mip, slice;
};
struct Targets {
	Attachment color[4];
	Attachment depth;		// depth, or depth and stencil
	bool srgb;				// draws encode sRGB into color targets that have an sRGB view
};

// The render state of a draw as ToGL holds it. OpenGL enums unless noted.
struct DrawState {
	// raster
	int viewport[4];		// Direct3D numbers: x, y from the top left, width, height
	float depthRange[2];
	bool scissor;
	int scissorBox[4];		// x, y, width, height in Direct3D numbers
	bool cull;
	unsigned cullFace, frontFace;
	unsigned polygonMode;
	float biasFactor, biasUnits;	// Direct3D's slope-scaled and constant depth bias (depth range units); zero when off
	// output
	bool blend;
	unsigned blendSource, blendDestination, blendEquation;
	float blendColor[4];
	unsigned colorMask;		// bit 0 red .. bit 3 alpha
	bool alphaToCoverage;
	// depth and stencil
	bool depthTest, depthWrite;
	unsigned depthFunction;
	bool stencil;
	unsigned stencilFunction[2];	// front, back
	unsigned stencilFail[2], stencilDepthFail[2], stencilPass[2];
	unsigned stencilRef, stencilReadMask, stencilWriteMask;
	// fixed function done in the shader
	bool alphaTest;
	unsigned alphaFunction;
	float alphaRef;
	bool clipPlane;
	float clipPlaneEquation[4];
};

// Sampler state as ToGL holds it: Direct3D values (D3DTADDRESS_*, D3DTEXF_*).
struct SamplerState {
	unsigned addressU, addressV, addressW;
	unsigned minFilter, magFilter, mipFilter;
	unsigned maxAnisotropy, minLod;
	bool compare, srgb;
	uint32_t borderColor;
	float lodBias;
};

// Where each SourceVertex field comes from (metal-shaders/source_common.metal).
enum VertexFormat { kVertexMissing, kVertexFloat1, kVertexFloat2, kVertexFloat3, kVertexFloat4,
					kVertexUByte4, kVertexUByte4N, kVertexShort2 };
struct VertexField {
	uint32_t stream, offset, stride, format;
};
enum { kVertexFields = 18, kVertexStreams = 4 };

struct Draw {
	// programs: ToGL labels, e.g. lightmappedgeneric_vs20, with the static and dynamic combo indices
	const char *vsName, *psName;
	int vsStatic, vsDynamic, psStatic, psDynamic;
	const char *material;	// for logs
	// constants
	const float *vc, *pc;	// float registers, 256 and 32 of four floats
	const int *vi;			// 16 int4 registers
	uint32_t vb, pb;		// bool registers, bit n is bn
	// vertices and indices
	VertexField fields[kVertexFields];
	Buffer *streams[kVertexStreams];
	Buffer *indices;
	size_t indexOffset;		// bytes
	int indexCount, baseVertex;
	unsigned primitive;		// GL_TRIANGLES, GL_TRIANGLE_STRIP, GL_LINES
	// textures
	Texture *textures[16];
	SamplerState samplers[16];
	DrawState state;
};

void SetTargets( const Targets &targets );
// Draws into the current targets. False: the draw has no shader files or could not be encoded;
// the reason is logged once.
bool DrawIndexed( const Draw &draw );
// Direct3D Clear: a rectangle (Direct3D numbers; NULL: the whole target) of the current targets.
void Clear( bool color, const float rgba[4], bool depth, float z, bool stencil, unsigned s, const int *rect );
// Shows a color texture in the window and ends the frame.
void Present( Texture *backBuffer, void *sdlWindow, bool vsync );
// StretchRect: copies a rectangle between textures, scaling with a linear or nearest filter.
void Blit( Texture *source, int sourceFace, int sourceMip, const int sourceRect[4], Texture *destination,
		   int destinationFace, int destinationMip, const int destinationRect[4], bool linear );

// Occlusion queries.
int BeginQuery();					// slot; -1 when none is free
void EndQuery( int slot );
bool QueryDone( int slot, uint64_t serial );
uint32_t QueryResult( int slot );
void ReleaseQuery( int slot );
void Flush();						// commits what is recorded so far (D3D: a flushed query)
void Finish();						// commits and waits

} // namespace mtl
