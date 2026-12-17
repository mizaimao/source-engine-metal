//========= Metal device for ToGL ==============================================================
//
// GLMContext and ToGL's resource classes for the Metal device. dxabstract.cpp drives these exactly
// as it drives the OpenGL ones in glmgr.cpp and cglm*.cpp; the difference is where the state goes:
// each draw and clear reads the context's state blocks and hands them to mtlbackend.mm.
//
// Built into libtoglmetal with TOGL_METAL defined; the OpenGL files it replaces are glmgr.cpp,
// cglmbuffer.cpp, cglmfbo.cpp, cglmquery.cpp and the OpenGL parts of cglmtex.cpp and
// cglmprogram.cpp.
//
//==============================================================================================
#include "togl/rendermechanism.h"
#include "tier0/icommandline.h"
#include "tier0/threadtools.h"
#include "tier1/convar.h"
#include "mtlbackend.h"

#include "appframework/ilaunchermgr.h"
extern ILauncherMgr *g_pLauncherMgr;

#include "tier0/memdbgon.h"

// Globals glmgr.cpp defines for the OpenGL build.
uint g_nTotalDrawsOrClears, g_nTotalVBLockBytes, g_nTotalIBLockBytes;
static ConVar mat_vsync( "mat_vsync", "0", 0, "Force sync to vertical retrace", true, 0.0, true, 1.0 );
ConVar gl_can_query_fast( "gl_can_query_fast", "0" );

void GLMDebugPrintf( const char *pMsg, ... )
{
	va_list args;
	va_start( args, pMsg );
	vprintf( pMsg, args );
	va_end( args );
}
static GLMgr *g_glmgr;

//===============================================================================
// GLMgr

void GLMgr::NewGLMgr( void )
{
	if ( !g_glmgr )
		g_glmgr = new GLMgr;
}

GLMgr *GLMgr::aGLMgr( void )
{
	return g_glmgr;
}

void GLMgr::DelGLMgr( void )
{
	delete g_glmgr;
	g_glmgr = NULL;
}

GLMgr::GLMgr()
{
}

GLMgr::~GLMgr()
{
}

GLMContext *GLMgr::NewContext( IDirect3DDevice9 *pDevice, GLMDisplayParams *params )
{
	if ( !mtl::Init() )
		Error( "Metal is not available on this Mac." );
	return new GLMContext( pDevice, params );
}

void GLMgr::DelContext( GLMContext *context )
{
	delete context;
}

void GLMgr::SetCurrentContext( GLMContext *context )
{
}

GLMContext *GLMgr::GetCurrentContext( void )
{
	return NULL;
}

//===============================================================================
// GLMContext

GLMContext::GLMContext( IDirect3DDevice9 *pDevice, GLMDisplayParams *params )
{
	m_nNumDirtySamplers = 0;
	m_bUseSamplerObjects = false;
	m_bTexClientStorage = false;
	m_nCurOwnerThreadId = ThreadGetCurrentId();
	m_nThreadOwnershipReleaseCounter = 0;
	m_pDevice = pDevice;
	m_nCurFrame = 0;
	m_nBatchCounter = 0;
	ClearCurAttribs();
	m_nCurPersistentBuffer = 0;
	m_bUseBoneUniformBuffers = false;
	m_nMaxUsedVertexProgramConstantsHint = 256;
	m_displayParamsValid = false;
	m_slowAssertEnable = m_slowSpewEnable = m_checkglErrorsAfterEveryBatch = m_slowCheckEnable = false;
	m_drawingLangAtFrameStart = m_drawingLang = kGLMGLSL;
	m_dwRenderThreadId = 0;
	m_bIsThreading = false;
	m_nsctx = NULL;
	m_ctx = NULL;

	// The caps the launcher reports for its OpenGL renderer; the Direct3D layer reads a few of them.
	memset( &m_caps, 0, sizeof( m_caps ) );
	uint *attribs = NULL;
	uint attribCount = 0;
	g_pLauncherMgr->GetDesiredPixelFormatAttribsAndRendererInfo( &attribs, &attribCount, &m_caps );
	m_caps.m_hasGammaWrites = true;
	m_caps.m_cantAttachSRGB = false;
	m_caps.m_hasOcclusionQuery = true;
	m_caps.m_hasFramebufferBlit = true;
	if ( m_caps.m_maxSamples < 1 )
		m_caps.m_maxSamples = 8;

	SetDisplayParams( params );
	m_texLayoutTable = new CGLMTexLayoutTable;
	// As the OpenGL context does: the game tests light glows with occlusion queries only when this is 1.
	gl_can_query_fast.SetValue( 1 );

	memset( m_samplers, 0, sizeof( m_samplers ) );
	for ( int i = 0; i < GLM_SAMPLER_COUNT; i++ )
	{
		GLMTexSamplingParams &sp = m_samplers[i].m_samp;
		sp.m_packed.m_addressU = D3DTADDRESS_WRAP;
		sp.m_packed.m_addressV = D3DTADDRESS_WRAP;
		sp.m_packed.m_addressW = D3DTADDRESS_WRAP;
		sp.m_packed.m_minFilter = D3DTEXF_POINT;
		sp.m_packed.m_magFilter = D3DTEXF_POINT;
		sp.m_packed.m_mipFilter = D3DTEXF_NONE;
		sp.m_packed.m_maxAniso = 1;
		sp.m_packed.m_isValid = true;
		sp.m_packed.m_compareMode = 0;
	}
	MarkAllSamplersDirty();
	m_activeTexture = -1;
	m_texLocks.EnsureCapacity( 16 );
	m_boundReadFBO = m_boundDrawFBO = m_drawingFBO = NULL;
	memset( m_drawingProgram, 0, sizeof( m_drawingProgram ) );
	m_bDirtyPrograms = true;
	memset( m_programParamsF, 0, sizeof( m_programParamsF ) );
	memset( m_programParamsB, 0, sizeof( m_programParamsB ) );
	memset( m_programParamsI, 0, sizeof( m_programParamsI ) );
	for ( uint i = 0; i < ARRAYSIZE( m_programParamsF ); i++ )
	{
		m_programParamsF[i].m_firstDirtySlotNonBone = 256;
		m_programParamsF[i].m_dirtySlotHighWaterNonBone = 0;
		m_programParamsF[i].m_dirtySlotHighWaterBone = 0;
	}
	m_paramWriteMode = eParamWriteDirtySlotRange;
	m_attribWriteMode = eAttribWriteDirty;
	m_pairCache = NULL;
	m_pBoundPair = NULL;
	m_fragDataMask = 0;
	memset( m_nBoundGLBuffer, 0xFF, sizeof( m_nBoundGLBuffer ) );
	memset( m_boundVertexAttribs, 0xFF, sizeof( m_boundVertexAttribs ) );
	m_lastKnownVertexAttribMask = 0;
	m_nNumSetVertexAttributes = 16;
	m_pNullFragmentProgram = NULL;
	m_preloadTexVertexProgram = m_preload2DTexFragmentProgram = m_preload3DTexFragmentProgram = m_preloadCubeTexFragmentProgram = NULL;
	SetVertexAttributes( NULL );
	m_debugFontTex = NULL;
	m_debugFontIndices = m_debugFontVertices = NULL;
	m_debugFrameIndex = -1;
	m_blitReadFBO = NewFBO();
	m_blitDrawFBO = NewFBO();
	for ( int i = 0; i < kGLMScratchFBOCount; i++ )
		m_scratchFBO[i] = NewFBO();
	m_destroyPBO = 0;
	Msg( "ToGL: Metal device on %s\n", mtl::DeviceName() );
}

GLMContext::~GLMContext()
{
	ProcessTextureDeletes();
	for ( int i = 0; i < kGLMScratchFBOCount; i++ )
		DelFBO( m_scratchFBO[i] );
	DelFBO( m_blitReadFBO );
	DelFBO( m_blitDrawFBO );
	delete m_texLayoutTable;
	mtl::Shutdown();
}

void GLMContext::MakeCurrent( bool bRenderThread )
{
	m_nCurOwnerThreadId = ThreadGetCurrentId();
}

void GLMContext::ReleaseCurrent( bool bRenderThread )
{
}

void GLMContext::PopulateCaps( void )
{
}

void GLMContext::DumpCaps( void )
{
}

const GLMRendererInfoFields &GLMContext::Caps( void )
{
	return m_caps;
}

void GLMContext::SetDefaultStates( void )
{
}

void GLMContext::ForceFlushStates()
{
}

void GLMContext::VerifyStates( void )
{
}

void GLMContext::MarkAllSamplersDirty()
{
	m_nNumDirtySamplers = GLM_SAMPLER_COUNT;
	for ( uint i = 0; i < GLM_SAMPLER_COUNT; i++ )
	{
		m_nDirtySamplerFlags[i] = 0;
		m_nDirtySamplers[i] = (uint8)i;
	}
}

void GLMContext::SaveColorMaskAndSetToDefault()
{
	m_ColorMaskSingle.Read( &m_SavedColorMask, 0 );
	GLColorMaskSingle_t all = { -1, -1, -1, -1 };
	m_ColorMaskSingle.Write( &all );
}

void GLMContext::RestoreSavedColorMask()
{
	m_ColorMaskSingle.Write( &m_SavedColorMask );
}

bool GLMContext::SetDisplayParams( GLMDisplayParams *params )
{
	m_displayParams = *params;
	m_displayParamsValid = true;
	return true;
}

void GLMContext::Reset()
{
}

void GLMContext::BeginFrame( void )
{
	m_debugFrameIndex++;
}

void GLMContext::EndFrame( void )
{
}

void GLMContext::CheckNative( void )
{
}

void GLMContext::GenDebugFontTex( void )
{
}

void GLMContext::DrawDebugText( float x, float y, float z, float drawCharWidth, float drawCharHeight, char *string )
{
}

//===============================================================================
// Programs. ToGL's translator still writes GLSL; the Metal device only reads the label line at the
// top, which names the Source shader and its combo (CGLMProgram::SetProgramText).

CGLMProgram *GLMContext::NewProgram( EGLMProgramType type, char *progString, const char *pShaderName )
{
	CGLMProgram *prog = new CGLMProgram( this, type );
	prog->SetProgramText( progString );
	prog->SetShaderName( pShaderName );
	return prog;
}

void GLMContext::DelProgram( CGLMProgram *pProg )
{
	for ( int i = 0; i < kGLMNumProgramTypes; i++ )
		if ( m_drawingProgram[i] == pProg )
			SetProgram( (EGLMProgramType)i, ( i == kGLMFragmentProgram ) ? m_pNullFragmentProgram : NULL );
	delete pProg;
}

void GLMContext::NullProgram( void )
{
}

void GLMContext::SetDrawingLang( EGLMProgramLang lang, bool immediate )
{
	m_drawingLang = lang;
}

void GLMContext::LinkShaderPair( CGLMProgram *vp, CGLMProgram *fp )
{
}

void GLMContext::ValidateShaderPair( CGLMProgram *vp, CGLMProgram *fp )
{
}

void GLMContext::ClearShaderPairCache( void )
{
}

void GLMContext::QueryShaderPair( int index, GLMShaderPairInfo *infoOut )
{
	memset( infoOut, 0, sizeof( *infoOut ) );
	infoOut->m_status = -1;
}

CGLMProgram::CGLMProgram( GLMContext *ctx, EGLMProgramType type )
{
	m_ctx = ctx;
	m_type = type;
	m_nHashTag = rand() ^ ( rand() << 15 );
	m_text = NULL;
	memset( &m_descs, 0, sizeof( m_descs ) );
	m_samplerMask = 0;
	m_samplerTypes = 0;
	m_fragDataMask = 0;
	m_numDrawBuffers = 0;
	memset( &m_drawBuffers, 0, sizeof( m_drawBuffers ) );
	m_maxSamplers = GLM_SAMPLER_COUNT;
	m_nNumUsedSamplers = GLM_SAMPLER_COUNT;
	m_maxVertexAttrs = kGLMVertexAttributeIndexMax;
	m_shaderName[0] = '\0';
	m_bTranslatedProgram = false;
	m_nCentroidMask = 0;
	m_nShadowDepthSamplerMask = 0;
	m_labelName[0] = '\0';
	m_labelIndex = -1;
	m_labelCombo = -1;
}

CGLMProgram::~CGLMProgram()
{
	if ( m_text )
	{
		free( m_text );
		m_text = NULL;
	}
	m_ctx = NULL;
}

void CGLMProgram::Compile( EGLMProgramLang lang )
{
	m_descs[lang].m_compiled = true;
	m_descs[lang].m_valid = true;
}

bool CGLMProgram::CheckValidity( EGLMProgramLang lang )
{
	return true;
}

void CGLMProgram::LogSlow( EGLMProgramLang lang )
{
}

//===============================================================================
// Textures

static mtl::Format MetalFormat( D3DFORMAT format, mtl::Swizzle &swizzle )
{
	swizzle = mtl::kSwizzleNone;
	switch ( format )
	{
		case D3DFMT_A8R8G8B8:
		case D3DFMT_Q8W8V8U8:
		case D3DFMT_A4R4G4B4:	// converted
		case D3DFMT_A1R5G5B5:	// converted
		case D3DFMT_A8L8:		// converted: luminance in red, green and blue
			return mtl::kFormatBGRA8;
		case D3DFMT_X8R8G8B8:
		case D3DFMT_X1R5G5B5:	// converted
		case D3DFMT_R5G6B5:		// converted
		case D3DFMT_R8G8B8:		// converted
			swizzle = mtl::kSwizzleOpaque;
			return mtl::kFormatBGRA8;
		case D3DFMT_L8:
			swizzle = mtl::kSwizzleLuminance;
			return mtl::kFormatR8;
		case D3DFMT_A8:				return mtl::kFormatA8;
		case D3DFMT_DXT1:
			swizzle = mtl::kSwizzleOpaque;	// OpenGL's RGB DXT1: no transparent texels
			return mtl::kFormatBC1;
		case D3DFMT_DXT3:			return mtl::kFormatBC2;
		case D3DFMT_DXT5:			return mtl::kFormatBC3;
		case D3DFMT_A16B16G16R16F:	return mtl::kFormatRGBA16F;
		case D3DFMT_A16B16G16R16:	return mtl::kFormatRGBA16;
		case D3DFMT_A32B32G32R32F:	return mtl::kFormatRGBA32F;
		case D3DFMT_R32F:			return mtl::kFormatR32F;
		case D3DFMT_D16:			return mtl::kFormatDepth16;
		case D3DFMT_D24X8:			return mtl::kFormatDepth32F;
		case D3DFMT_D24S8:			return mtl::kFormatDepth32FStencil8;
		default:					return mtl::kFormatNone;
	}
}

// Texels in the Direct3D layout the game writes, turned into what the Metal format holds. Returns
// false when the format is stored as is.
static bool ConvertRow( D3DFORMAT format, const unsigned char *src, unsigned char *dst, int count )
{
	switch ( format )
	{
		case D3DFMT_A4R4G4B4:
			for ( int i = 0; i < count; i++, src += 2, dst += 4 )
			{
				const uint v = src[0] | ( src[1] << 8 );
				dst[0] = ( v & 0xF ) * 17;
				dst[1] = ( ( v >> 4 ) & 0xF ) * 17;
				dst[2] = ( ( v >> 8 ) & 0xF ) * 17;
				dst[3] = ( ( v >> 12 ) & 0xF ) * 17;
			}
			return true;
		case D3DFMT_A1R5G5B5:
		case D3DFMT_X1R5G5B5:
			for ( int i = 0; i < count; i++, src += 2, dst += 4 )
			{
				const uint v = src[0] | ( src[1] << 8 );
				const uint b = v & 0x1F, g = ( v >> 5 ) & 0x1F, r = ( v >> 10 ) & 0x1F;
				dst[0] = ( b << 3 ) | ( b >> 2 );
				dst[1] = ( g << 3 ) | ( g >> 2 );
				dst[2] = ( r << 3 ) | ( r >> 2 );
				dst[3] = ( v & 0x8000 ) ? 255 : 0;
			}
			return true;
		case D3DFMT_R5G6B5:
			for ( int i = 0; i < count; i++, src += 2, dst += 4 )
			{
				const uint v = src[0] | ( src[1] << 8 );
				const uint b = v & 0x1F, g = ( v >> 5 ) & 0x3F, r = ( v >> 11 ) & 0x1F;
				dst[0] = ( b << 3 ) | ( b >> 2 );
				dst[1] = ( g << 2 ) | ( g >> 4 );
				dst[2] = ( r << 3 ) | ( r >> 2 );
				dst[3] = 255;
			}
			return true;
		case D3DFMT_R8G8B8:
			for ( int i = 0; i < count; i++, src += 3, dst += 4 )
			{
				dst[0] = src[0];
				dst[1] = src[1];
				dst[2] = src[2];
				dst[3] = 255;
			}
			return true;
		case D3DFMT_A8L8:
			for ( int i = 0; i < count; i++, src += 2, dst += 4 )
			{
				dst[0] = dst[1] = dst[2] = src[0];
				dst[3] = src[1];
			}
			return true;
		default:
			return false;
	}
}

// The reverse, for readbacks of converted formats.
static void UnconvertRow( D3DFORMAT format, const unsigned char *src, unsigned char *dst, int count )
{
	for ( int i = 0; i < count; i++, src += 4 )
	{
		const uint b = src[0], g = src[1], r = src[2], a = src[3];
		switch ( format )
		{
			case D3DFMT_A4R4G4B4:
			{
				const uint v = ( b >> 4 ) | ( ( g >> 4 ) << 4 ) | ( ( r >> 4 ) << 8 ) | ( ( a >> 4 ) << 12 );
				dst[0] = v & 0xFF; dst[1] = v >> 8; dst += 2;
				break;
			}
			case D3DFMT_A1R5G5B5:
			case D3DFMT_X1R5G5B5:
			{
				const uint v = ( b >> 3 ) | ( ( g >> 3 ) << 5 ) | ( ( r >> 3 ) << 10 ) | ( a >= 128 ? 0x8000 : 0 );
				dst[0] = v & 0xFF; dst[1] = v >> 8; dst += 2;
				break;
			}
			case D3DFMT_R5G6B5:
			{
				const uint v = ( b >> 3 ) | ( ( g >> 2 ) << 5 ) | ( ( r >> 3 ) << 11 );
				dst[0] = v & 0xFF; dst[1] = v >> 8; dst += 2;
				break;
			}
			case D3DFMT_R8G8B8:
				dst[0] = b; dst[1] = g; dst[2] = r; dst += 3;
				break;
			case D3DFMT_A8L8:
				dst[0] = r; dst[1] = a; dst += 2;
				break;
			default:
				break;
		}
	}
}

static mtl::Texture *MetalTex( CGLMTex *tex )
{
	return tex ? (mtl::Texture *)tex->m_metalTex : NULL;
}

CGLMTex::CGLMTex( GLMContext *ctx, GLMTexLayout *layout, uint levels, const char *debugLabel )
{
	static GLuint s_names;
#if GLMDEBUG
	m_pPrevTex = m_pNextTex = NULL;
#endif
	m_nLastResolvedBatchCounter = ctx->m_nBatchCounter;
	m_layout = layout;
	m_texGLTarget = layout->m_key.m_texGLTarget;
	m_nSamplerType = SAMPLER_TYPE_UNUSED;
	switch ( m_texGLTarget )
	{
		case GL_TEXTURE_CUBE_MAP:	m_nSamplerType = SAMPLER_TYPE_CUBE; break;
		case GL_TEXTURE_2D:			m_nSamplerType = SAMPLER_TYPE_2D; break;
		case GL_TEXTURE_3D:			m_nSamplerType = SAMPLER_TYPE_3D; break;
		default:					Assert( 0 ); break;
	}
	m_maxActiveMip = -1;
	m_minActiveMip = 999;
	m_ctx = ctx;
	m_rtAttachCount = 0;
	m_texName = ++s_names;
	m_pBlitSrcFBO = m_pBlitDstFBO = NULL;
	m_texClientStorage = false;
	m_texPreloaded = false;
	m_debugLabel = debugLabel ? strdup( debugLabel ) : NULL;
	m_rboName = 0;
	m_SamplingParams.SetToDefaults();
	m_backing = NULL;
	m_lockCount = 0;
	m_srgbFlipCount = 0;
	m_sliceFlags.SetCount( m_layout->m_sliceCount );
	for ( int i = 0; i < m_layout->m_sliceCount; i++ )
		m_sliceFlags[i] = 0;

	const GLMTexLayoutKey &key = layout->m_key;
	mtl::TextureDesc desc;
	memset( &desc, 0, sizeof( desc ) );
	desc.type = m_texGLTarget == GL_TEXTURE_CUBE_MAP ? mtl::kTextureCube : m_texGLTarget == GL_TEXTURE_3D ? mtl::kTexture3D : mtl::kTexture2D;
	desc.format = MetalFormat( layout->m_format->m_d3dFormat, desc.swizzle );
	desc.width = key.m_xSize;
	desc.height = key.m_ySize;
	desc.depth = key.m_zSize;
	desc.mips = layout->m_mipCount;
	desc.samples = 1;
	desc.renderTarget = ( key.m_texFlags & kGLMTexRenderable ) != 0;
	desc.srgbView = ( key.m_texFlags & kGLMTexSRGB ) != 0;
	desc.label = debugLabel;
	m_metalTex = NULL;
	if ( desc.format == mtl::kFormatNone )
		Warning( "ToGL Metal: texture format %s is not supported (%s)\n", layout->m_format->m_formatSummary, debugLabel ? debugLabel : "?" );
	else
		m_metalTex = mtl::CreateTexture( desc );
}

CGLMTex::~CGLMTex()
{
	if ( m_pBlitSrcFBO )
	{
		m_ctx->DelFBO( m_pBlitSrcFBO );
		m_pBlitSrcFBO = NULL;
	}
	if ( m_pBlitDstFBO )
	{
		m_ctx->DelFBO( m_pBlitDstFBO );
		m_pBlitDstFBO = NULL;
	}
	// Units and target sets that still name it forget it.
	for ( int i = 0; i < GLM_SAMPLER_COUNT; i++ )
		if ( m_ctx->m_samplers[i].m_pBoundTex == this )
			m_ctx->m_samplers[i].m_pBoundTex = NULL;
	mtl::ReleaseTexture( MetalTex( this ) );
	m_metalTex = NULL;
	m_ctx->m_texLayoutTable->DelLayoutRef( m_layout );
	m_layout = NULL;
	if ( m_backing )
	{
		free( m_backing );
		m_backing = NULL;
	}
	if ( m_debugLabel )
	{
		free( m_debugLabel );
		m_debugLabel = NULL;
	}
	m_ctx = NULL;
}

void CGLMTex::ReadTexels( GLMTexLockDesc *desc, bool readWholeSlice )
{
	Assert( readWholeSlice );
	GLMTexLayoutSlice *slice = &m_layout->m_slices[desc->m_sliceIndex];
	GLMTexFormatDesc *format = m_layout->m_format;
	char *dst = m_backing + slice->m_storageOffset;
	const int mip = desc->m_req.m_mip, face = desc->m_req.m_face;
	mtl::Swizzle swizzle;
	const bool converted = MetalFormat( format->m_d3dFormat, swizzle ) == mtl::kFormatBGRA8 &&
		format->m_bytesPerSquareChunk != 4;
	const int w = slice->m_xSize, h = slice->m_ySize, d = slice->m_zSize;
	if ( converted )
	{
		CUtlVector<unsigned char> temp;
		temp.SetCount( w * h * d * 4 );
		mtl::ReadTexture( MetalTex( this ), face, mip, temp.Base(), w * 4, w * h * 4 );
		for ( int row = 0; row < h * d; row++ )
			UnconvertRow( format->m_d3dFormat, temp.Base() + row * w * 4, (unsigned char *)dst + row * w * format->m_bytesPerSquareChunk, w );
	}
	else
	{
		const int chunk = format->m_chunkSize;
		const int rowBytes = ( ( w + chunk - 1 ) / chunk ) * format->m_bytesPerSquareChunk;
		const int rows = ( h + chunk - 1 ) / chunk;
		mtl::ReadTexture( MetalTex( this ), face, mip, dst, rowBytes, rowBytes * rows );
	}
	// Partly updated textures are read back once and then keep their copy, so the next partial
	// update does not wait for the GPU again.
	m_texClientStorage = true;
}

void CGLMTex::WriteTexels( GLMTexLockDesc *desc, bool writeWholeSlice, bool noDataWrite )
{
	GLMTexLayoutSlice *slice = &m_layout->m_slices[desc->m_sliceIndex];
	GLMTexFormatDesc *format = m_layout->m_format;
	const int mip = desc->m_req.m_mip;

	// OpenGL's base and max level follow the levels written (GL_TEXTURE_BASE_LEVEL / MAX_LEVEL).
	bool levelsChanged = false;
	if ( mip > m_maxActiveMip )
	{
		m_maxActiveMip = mip;
		levelsChanged = true;
	}
	if ( mip < m_minActiveMip )
	{
		m_minActiveMip = mip;
		levelsChanged = true;
	}
	if ( levelsChanged )
		mtl::SetTextureLevels( MetalTex( this ), m_minActiveMip, m_maxActiveMip - m_minActiveMip + 1 );

	m_sliceFlags[desc->m_sliceIndex] |= kSliceValid;
	if ( noDataWrite || !m_backing )
		return;

	GLMRegion box;
	if ( writeWholeSlice )
	{
		box.xmin = box.ymin = box.zmin = 0;
		box.xmax = slice->m_xSize;
		box.ymax = slice->m_ySize;
		box.zmax = slice->m_zSize;
	}
	else
		box = desc->m_req.m_region;

	const char *base = m_backing + slice->m_storageOffset;
	const int chunk = format->m_chunkSize, bpc = format->m_bytesPerSquareChunk;
	const int rowBytes = ( ( slice->m_xSize + chunk - 1 ) / chunk ) * bpc;
	const int sliceRows = ( slice->m_ySize + chunk - 1 ) / chunk;
	if ( chunk > 1 )
	{
		// Compressed: whole blocks; ToGL writes whole slices here.
		box.xmin = box.ymin = 0;
		box.xmax = slice->m_xSize;
		box.ymax = slice->m_ySize;
	}
	const int w = box.xmax - box.xmin, h = box.ymax - box.ymin, d = box.zmax - box.zmin;
	if ( w <= 0 || h <= 0 || d <= 0 )
		return;

	if ( format->m_d3dFormat == D3DFMT_V8U8 )
	{
		static bool warned;
		if ( !warned )
			Warning( "ToGL Metal: V8U8 textures are not supported (%s)\n", m_debugLabel ? m_debugLabel : "?" );
		warned = true;
		return;
	}

	unsigned char probe[4];
	if ( ConvertRow( format->m_d3dFormat, (const unsigned char *)base, probe, 0 ) )
	{
		CUtlVector<unsigned char> temp;
		temp.SetCount( w * h * d * 4 );
		for ( int z = 0; z < d; z++ )
			for ( int y = 0; y < h; y++ )
			{
				const unsigned char *src = (const unsigned char *)base + ( box.zmin + z ) * rowBytes * sliceRows + ( box.ymin + y ) * rowBytes + box.xmin * bpc;
				ConvertRow( format->m_d3dFormat, src, temp.Base() + ( z * h + y ) * w * 4, w );
			}
		mtl::UploadTexture( MetalTex( this ), desc->m_req.m_face, mip, box.xmin, box.ymin, box.zmin, w, h, d, temp.Base(), w * 4, w * h * 4, temp.Count() );
	}
	else
	{
		const char *src = base + box.zmin * rowBytes * sliceRows + ( box.ymin / chunk ) * rowBytes + ( box.xmin / chunk ) * bpc;
		// From the region's first byte to its last: a whole slice's worth would read past the end of the
		// backing when the region is not at the top (a glyph added low on a font page).
		const size_t rows = ( h + chunk - 1 ) / chunk, rowLength = (size_t)( ( w + chunk - 1 ) / chunk ) * bpc;
		const size_t bytes = (size_t)( d - 1 ) * rowBytes * sliceRows + ( rows - 1 ) * rowBytes + rowLength;
		mtl::UploadTexture( MetalTex( this ), desc->m_req.m_face, mip, box.xmin, box.ymin, box.zmin, w, h, d, src, rowBytes, rowBytes * sliceRows, bytes );
	}
}

void CGLMTex::HandleSRGBMismatch( bool srgb, int &srgbFlipCount )
{
	// Every format with an sRGB twin is made with an sRGB view; the sampler picks one per draw.
}

void CGLMTex::ResetSRGB( bool srgb, bool noDataWrite )
{
}

CGLMTex *GLMContext::NewTex( GLMTexLayoutKey *key, uint levels, const char *debugLabel )
{
	GLMTexLayout *layout = m_texLayoutTable->NewLayoutRef( key );
	return new CGLMTex( this, layout, levels, debugLabel );
}

void GLMContext::DelTex( CGLMTex *tex )
{
	m_DeleteTextureQueue.PushItem( tex );
}

void GLMContext::ProcessTextureDeletes()
{
	CGLMTex *tex;
	while ( m_DeleteTextureQueue.PopItem( &tex ) )
		delete tex;
}

void GLMContext::PreloadTex( CGLMTex *tex, bool force )
{
}

GLuint GLMContext::CreateTex( GLenum texBind, GLenum internalFormat )
{
	return 0;
}

void GLMContext::CleanupTex( GLenum texBind, GLMTexLayout *pLayout, GLuint tex )
{
}

void GLMContext::DestroyTex( GLenum texBind, GLMTexLayout *pLayout, GLuint tex )
{
}

GLuint GLMContext::FillTexCache( bool holdOne, int newTextures )
{
	return 0;
}

void GLMContext::PurgeTexCache()
{
}

void GLMContext::BindTexToTMU( CGLMTex *pTex, int tmu )
{
}

static void MetalRect( const GLMRect *r, int out[4] )
{
	out[0] = r->xmin;
	out[1] = r->ymin;
	out[2] = r->xmax - r->xmin;
	out[3] = r->ymax - r->ymin;
}

void GLMContext::Blit2( CGLMTex *srcTex, GLMRect *srcRect, int srcFace, int srcMip, CGLMTex *dstTex, GLMRect *dstRect, int dstFace, int dstMip, uint filter )
{
	BlitTex( srcTex, srcRect, srcFace, srcMip, dstTex, dstRect, dstFace, dstMip, filter, true );
}

void GLMContext::BlitTex( CGLMTex *srcTex, GLMRect *srcRect, int srcFace, int srcMip, CGLMTex *dstTex, GLMRect *dstRect, int dstFace, int dstMip, GLenum filter, bool useBlitFB )
{
	int sr[4], dr[4];
	MetalRect( srcRect, sr );
	MetalRect( dstRect, dr );
	mtl::Blit( MetalTex( srcTex ), srcFace, srcMip, sr, MetalTex( dstTex ), dstFace, dstMip, dr, filter == GL_LINEAR );
}

void GLMContext::ResolveTex( CGLMTex *tex, bool forceDirty )
{
	// Multisampled targets are resolved where their pass ends.
}

//===============================================================================
// Framebuffers

CGLMFBO *GLMContext::NewFBO( void )
{
	return new CGLMFBO( this );
}

void GLMContext::DelFBO( CGLMFBO *fbo )
{
	if ( m_drawingFBO == fbo )
		m_drawingFBO = NULL;
	if ( m_boundDrawFBO == fbo )
		m_boundDrawFBO = NULL;
	if ( m_boundReadFBO == fbo )
		m_boundReadFBO = NULL;
	delete fbo;
}

void GLMContext::BindFBOToCtx( CGLMFBO *fbo, GLenum bindPoint )
{
	if ( bindPoint == GL_FRAMEBUFFER_EXT || bindPoint == GL_DRAW_FRAMEBUFFER_EXT )
		m_boundDrawFBO = fbo;
	if ( bindPoint == GL_FRAMEBUFFER_EXT || bindPoint == GL_READ_FRAMEBUFFER_EXT )
		m_boundReadFBO = fbo;
}

CGLMFBO::CGLMFBO( GLMContext *ctx )
{
	static GLuint s_names;
	m_ctx = ctx;
	m_name = ++s_names;
	memset( m_attach, 0, sizeof( m_attach ) );
}

CGLMFBO::~CGLMFBO()
{
	for ( int i = 0; i < kAttCount; i++ )
		if ( m_attach[i].m_tex )
			TexDetach( (EGLMFBOAttachment)i );
}

void CGLMFBO::TexAttach( GLMFBOTexAttachParams *params, EGLMFBOAttachment attachIndex, GLenum fboBindPoint )
{
	if ( m_attach[attachIndex].m_tex )
		TexDetach( attachIndex, fboBindPoint );
	m_attach[attachIndex] = *params;
	if ( params->m_tex )
		params->m_tex->m_rtAttachCount++;
}

void CGLMFBO::TexDetach( EGLMFBOAttachment attachIndex, GLenum fboBindPoint )
{
	if ( m_attach[attachIndex].m_tex )
	{
		m_attach[attachIndex].m_tex->m_rtAttachCount--;
		memset( &m_attach[attachIndex], 0, sizeof( m_attach[attachIndex] ) );
	}
}

void CGLMFBO::TexScrub( CGLMTex *tex )
{
	for ( int i = 0; i < kAttCount; i++ )
		if ( m_attach[i].m_tex == tex )
			TexDetach( (EGLMFBOAttachment)i );
}

bool CGLMFBO::IsReady( void )
{
	return true;
}

//===============================================================================
// Buffers

char ALIGN16 CGLMBuffer::m_StaticBuffers[GL_MAX_STATIC_BUFFERS][GL_STATIC_BUFFER_SIZE] ALIGN16_POST;
bool CGLMBuffer::m_bStaticBufferUsed[GL_MAX_STATIC_BUFFERS];
bool g_bUsePseudoBufs = false;

CPersistentBuffer::CPersistentBuffer() : m_nSize( 0 ), m_type( kGLMNumBufferTypes ), m_buffGLTarget( 0 ), m_nHandle( 0 ), m_pImmutablePersistentBuf( NULL ), m_nOffset( 0 )
#ifdef HAVE_GL_ARB_SYNC
	, m_nSyncObj( 0 )
#endif
{
}

CPersistentBuffer::~CPersistentBuffer()
{
}

CGLMBuffer::CGLMBuffer( GLMContext *pCtx, EGLMBufferType type, uint size, uint options )
{
	static GLuint s_names;
	m_pCtx = pCtx;
	m_type = type;
	m_nSize = size;
	m_nActualSize = size;
	m_bDynamic = ( options & GLMBufferOptionDynamic ) != 0;
	m_buffGLTarget = type == kGLMIndexBuffer ? GL_ELEMENT_ARRAY_BUFFER_ARB : GL_ARRAY_BUFFER_ARB;
	m_nHandle = ++s_names;
	m_nRevision = rand();
	m_bEnableAsyncMap = m_bEnableExplicitFlush = false;
	m_bMapped = false;
	m_dirtyMinOffset = m_dirtyMaxOffset = 0;
	m_pLastMappedAddress = NULL;
	m_nPinnedMemoryOfs = -1;
	m_nPersistentBufferStartOffset = 0;
	m_bUsingPersistentBuffer = false;
	m_bPseudo = false;
	m_pActualPseudoBuf = m_pPseudoBuf = m_pStaticBuffer = NULL;
	memset( &m_LockParams, 0, sizeof( m_LockParams ) );
	m_metalBuffer = mtl::CreateBuffer( size );
}

CGLMBuffer::~CGLMBuffer()
{
	mtl::ReleaseBuffer( (mtl::Buffer *)m_metalBuffer );
	m_metalBuffer = NULL;
}

void CGLMBuffer::SetModes( bool bAsyncMap, bool bExplicitFlush, bool bForce )
{
	m_bEnableAsyncMap = bAsyncMap;
	m_bEnableExplicitFlush = bExplicitFlush;
}

void CGLMBuffer::FlushRange( uint offset, uint size )
{
}

GLuint CGLMBuffer::GetHandle() const
{
	return m_nHandle;
}

void CGLMBuffer::Lock( GLMBuffLockParams *pParams, char **pAddressOut )
{
	*pAddressOut = NULL;
	if ( m_bMapped || pParams->m_nOffset >= m_nSize || pParams->m_nOffset + pParams->m_nSize > m_nSize )
	{
		DXABSTRACT_BREAK_ON_ERROR();
		return;
	}
	m_LockParams = *pParams;
	if ( pParams->m_bDiscard )
		m_nRevision++;
	char *base = (char *)mtl::LockBuffer( (mtl::Buffer *)m_metalBuffer, pParams->m_bDiscard, pParams->m_bNoOverwrite );
	m_pLastMappedAddress = (float *)( base + pParams->m_nOffset );
	m_bMapped = true;
	*pAddressOut = (char *)m_pLastMappedAddress;
}

void CGLMBuffer::Unlock( int nActualSize, const void *pActualData )
{
	if ( !m_bMapped )
	{
		DXABSTRACT_BREAK_ON_ERROR();
		return;
	}
	if ( nActualSize < 0 )
		nActualSize = m_LockParams.m_nSize;
	if ( pActualData && pActualData != m_pLastMappedAddress && nActualSize > 0 )
		memcpy( m_pLastMappedAddress, pActualData, nActualSize );
	m_bMapped = false;
	m_pLastMappedAddress = NULL;
}

CGLMBuffer *GLMContext::NewBuffer( EGLMBufferType type, uint size, uint options )
{
	return new CGLMBuffer( this, type, size, options );
}

void GLMContext::DelBuffer( CGLMBuffer *buff )
{
	delete buff;
}

void GLMContext::BindBufferToCtx( EGLMBufferType type, CGLMBuffer *buff, bool force )
{
}

//===============================================================================
// Queries

uint CGLMQuery::s_nTotalOcclusionQueryCreatesOrDeletes;

CGLMQuery::CGLMQuery( GLMContext *ctx, GLMQueryParams *params )
{
	m_ctx = ctx;
	m_params = *params;
	m_name = 0;
	m_syncobj = 0;
	m_started = m_stopped = m_done = false;
	m_nullQuery = false;
	m_metalSlot = -1;
	m_metalSerial = 0;
}

CGLMQuery::~CGLMQuery()
{
	mtl::ReleaseQuery( m_metalSlot );
}

void CGLMQuery::Start( void )
{
	if ( m_params.m_type == EOcclusion )
	{
		mtl::ReleaseQuery( m_metalSlot );
		m_metalSlot = mtl::BeginQuery();
	}
	m_metalSerial = mtl::CurrentSerial();
	m_started = true;
	m_stopped = false;
	m_done = false;
	if ( m_params.m_type == EFence )
		m_stopped = true;	// a fence stops itself, as in ToGL
}

void CGLMQuery::Stop( void )
{
	if ( m_stopped )
		return;
	if ( m_params.m_type == EOcclusion )
		mtl::EndQuery( m_metalSlot );
	m_metalSerial = mtl::CurrentSerial();
	m_stopped = true;
}

bool CGLMQuery::IsDone( void )
{
	if ( !m_started || !m_stopped )
		return true;
	if ( !m_done )
		m_done = mtl::QueryDone( m_metalSlot, m_metalSerial );
	return m_done;
}

void CGLMQuery::Complete( uint *result )
{
	if ( m_started && m_stopped && !IsDone() )
	{
		if ( mtl::CurrentSerial() == m_metalSerial )
			mtl::Flush();
		while ( !IsDone() )
			ThreadSleep( 0 );
	}
	if ( result )
		*result = m_params.m_type == EOcclusion ? mtl::QueryResult( m_metalSlot ) : 0;
	// As in ToGL: a completed query has to be issued again before its next GetData.
	m_started = m_stopped = m_done = false;
}

bool CGLMQuery::IsStarted( void )
{
	return m_started;
}

bool CGLMQuery::IsStopped( void )
{
	return m_stopped;
}

CGLMQuery *GLMContext::NewQuery( GLMQueryParams *params )
{
	return new CGLMQuery( this, params );
}

void GLMContext::DelQuery( CGLMQuery *query )
{
	delete query;
}

//===============================================================================
// Drawing

// The target set the draw goes into: the drawing framebuffer's attachments.
struct MetalAccess
{
	static void Targets( GLMContext *ctx, CGLMFBO *fbo, bool srgb );
	static void State( GLMContext *ctx, mtl::DrawState &d );
};

void MetalAccess::Targets( GLMContext *ctx, CGLMFBO *fbo, bool srgb )
{
	mtl::Targets t;
	memset( &t, 0, sizeof( t ) );
	if ( fbo )
	{
		for ( int i = 0; i < 4; i++ )
		{
			const GLMFBOTexAttachParams &a = fbo->m_attach[kAttColor0 + i];
			t.color[i].texture = MetalTex( a.m_tex );
			t.color[i].face = a.m_face;
			t.color[i].mip = a.m_mip;
			t.color[i].slice = a.m_zslice;
		}
		const GLMFBOTexAttachParams &d = fbo->m_attach[kAttDepthStencil].m_tex ? fbo->m_attach[kAttDepthStencil] : fbo->m_attach[kAttDepth];
		t.depth.texture = MetalTex( d.m_tex );
		t.depth.face = d.m_face;
		t.depth.mip = d.m_mip;
		t.depth.slice = d.m_zslice;
	}
	t.srgb = srgb;
	mtl::SetTargets( t );
}

void GLMContext::Clear( bool color, unsigned long colorValue, bool depth, float depthValue, bool stencil, unsigned int stencilValue, GLScissorBox_t *box )
{
	++m_nBatchCounter;
	MetalAccess::Targets( this, m_drawingFBO, m_BlendEnableSRGB.GetData().enable != 0 );
	const float rgba[4] = {
		( ( colorValue >> 16 ) & 0xFF ) / 255.0f,
		( ( colorValue >> 8 ) & 0xFF ) / 255.0f,
		( colorValue & 0xFF ) / 255.0f,
		( ( colorValue >> 24 ) & 0xFF ) / 255.0f };
	int rect[4];
	const int *r = NULL;
	if ( box )
	{
		rect[0] = box->x; rect[1] = box->y; rect[2] = box->width; rect[3] = box->height;
		r = rect;
	}
	else if ( m_ScissorEnable.GetData().enable )
	{
		// OpenGL's clear stays inside the scissor box.
		const GLScissorBox_t &s = m_ScissorBox.GetData();
		rect[0] = s.x; rect[1] = s.y; rect[2] = s.width; rect[3] = s.height;
		r = rect;
	}
	mtl::Clear( color, rgba, depth, depthValue, stencil, stencilValue, r );
}

void GLMContext::FlushDrawStatesNoShaders()
{
}

void MetalAccess::State( GLMContext *ctx, mtl::DrawState &d )
{
	memset( &d, 0, sizeof( d ) );
	const GLViewportBox_t &vp = ctx->m_ViewportBox.GetData();
	d.viewport[0] = vp.x; d.viewport[1] = vp.y; d.viewport[2] = vp.width; d.viewport[3] = vp.height;
	const GLViewportDepthRange_t &range = ctx->m_ViewportDepthRange.GetData();
	d.depthRange[0] = (float)range.flNear;
	d.depthRange[1] = (float)range.flFar;
	d.scissor = ctx->m_ScissorEnable.GetData().enable != 0;
	const GLScissorBox_t &sb = ctx->m_ScissorBox.GetData();
	d.scissorBox[0] = sb.x; d.scissorBox[1] = sb.y; d.scissorBox[2] = sb.width; d.scissorBox[3] = sb.height;
	d.cull = ctx->m_CullFaceEnable.GetData().enable != 0;
	d.cullFace = GL_BACK;
	d.frontFace = ctx->m_CullFrontFace.GetData().value;
	d.polygonMode = ctx->m_PolygonMode.GetData().values[0];
	const GLDepthBias_t &bias = ctx->m_DepthBias.GetData();
	d.biasFactor = bias.factor;
	d.biasUnits = bias.units;
	d.blend = ctx->m_BlendEnable.GetData().enable != 0;
	d.blendSource = ctx->m_BlendFactor.GetData().srcfactor;
	d.blendDestination = ctx->m_BlendFactor.GetData().dstfactor;
	d.blendEquation = ctx->m_BlendEquation.GetData().equation;
	const GLBlendColor_t &bc = ctx->m_BlendColor.GetData();
	d.blendColor[0] = bc.r; d.blendColor[1] = bc.g; d.blendColor[2] = bc.b; d.blendColor[3] = bc.a;
	const GLColorMaskSingle_t &cm = ctx->m_ColorMaskSingle.GetData();
	d.colorMask = ( cm.r ? 1 : 0 ) | ( cm.g ? 2 : 0 ) | ( cm.b ? 4 : 0 ) | ( cm.a ? 8 : 0 );
	d.alphaToCoverage = ctx->m_AlphaToCoverageEnable.GetData().enable != 0;
	d.depthTest = ctx->m_DepthTestEnable.GetData().enable != 0;
	d.depthFunction = ctx->m_DepthFunc.GetData().func;
	d.depthWrite = ctx->m_DepthMask.GetData().mask != 0;
	d.stencil = ctx->m_StencilTestEnable.GetData().enable != 0;
	const GLStencilFunc_t &sf = ctx->m_StencilFunc.GetData();
	d.stencilFunction[0] = sf.frontfunc;
	d.stencilFunction[1] = sf.backfunc;
	d.stencilRef = sf.ref;
	d.stencilReadMask = sf.mask;
	d.stencilWriteMask = ctx->m_StencilWriteMask.GetData().mask;
	for ( int f = 0; f < 2; f++ )
	{
		GLStencilOp_t op;
		ctx->m_StencilOp.ReadIndex( &op, f, 0 );
		d.stencilFail[f] = op.sfail;
		d.stencilDepthFail[f] = op.dpfail;
		d.stencilPass[f] = op.dppass;
	}
	d.alphaTest = ctx->m_AlphaTestEnable.GetData().enable != 0;
	d.alphaFunction = ctx->m_AlphaTestFunc.GetData().func;
	d.alphaRef = ctx->m_AlphaTestFunc.GetData().ref;
	GLClipPlaneEnable_t clip;
	ctx->m_ClipPlaneEnable.ReadIndex( &clip, 0, 0 );
	d.clipPlane = clip.enable != 0;
	GLClipPlaneEquation_t eq;
	ctx->m_ClipPlaneEquation.ReadIndex( &eq, 0, 0 );
	d.clipPlaneEquation[0] = eq.x; d.clipPlaneEquation[1] = eq.y; d.clipPlaneEquation[2] = eq.z; d.clipPlaneEquation[3] = eq.w;
}
const char *MetalCurrentMaterial();

static int MetalFieldOf( unsigned char semantic )
{
	switch ( semantic )
	{
		case 0x00: return 0;
		case 0x01: return 1;
		case 0x10: return 2;
		case 0x20: return 3;
		case 0x30: return 4;
		case 0x31: return 5;
		case 0x60: return 14;
		case 0x70: return 15;
		case 0xA0: return 16;
		case 0xA1: return 17;
	}
	return semantic >= 0x50 && semantic <= 0x57 ? 6 + ( semantic - 0x50 ) : -1;
}

void GLMContext::DrawRangeElements( GLenum mode, GLuint start, GLuint end, GLsizei count, GLenum type, const GLvoid *indices, uint baseVertex, CGLMBuffer *pIndexBuf )
{
	++m_nBatchCounter;
	CGLMProgram *vp = m_drawingProgram[kGLMVertexProgram], *fp = m_drawingProgram[kGLMFragmentProgram];
	IDirect3DVertexDeclaration9 *decl = m_pDevice->m_pVertDecl;
	if ( !vp || !fp || !decl || !pIndexBuf )
	{
		static int s_reported;
		if ( s_reported++ < 4 )
			Warning( "Metal device: a draw without %s is dropped (material %s)\n", !vp ? "a vertex shader" : !fp ? "a pixel shader" :
				!decl ? "a vertex declaration" : "an index buffer", MetalCurrentMaterial() ? MetalCurrentMaterial() : "?" );
		return;
	}

	mtl::Draw draw;
	memset( &draw, 0, sizeof( draw ) );
	draw.vsName = vp->m_labelName;
	draw.vsStatic = vp->m_labelIndex;
	draw.vsDynamic = vp->m_labelCombo;
	draw.psName = fp->m_labelName;
	draw.psStatic = fp->m_labelIndex;
	draw.psDynamic = fp->m_labelCombo;
	draw.material = MetalCurrentMaterial();
	draw.vc = &m_programParamsF[kGLMVertexProgram].m_values[0][0];
	draw.pc = &m_programParamsF[kGLMFragmentProgram].m_values[0][0];
	draw.vi = &m_programParamsI[kGLMVertexProgram].m_values[0][0];
	for ( int i = 0; i < 16; i++ )
	{
		draw.vb |= m_programParamsB[kGLMVertexProgram].m_values[i] ? 1u << i : 0;
		draw.pb |= m_programParamsB[kGLMFragmentProgram].m_values[i] ? 1u << i : 0;
	}

	// Vertex fields from the declaration, the way glmgr_flush.inl points OpenGL's arrays at them.
	for ( uint e = 0; e < decl->m_elemCount; e++ )
	{
		const D3DVERTEXELEMENT9_GL &elem = decl->m_elements[e];
		const int field = MetalFieldOf( ( elem.m_dxdecl.Usage << 4 ) | elem.m_dxdecl.UsageIndex );
		const uint stream = elem.m_dxdecl.Stream;
		if ( field < 0 || stream >= mtl::kVertexStreams )
			continue;
		CGLMBuffer *buf = m_pDevice->m_vtx_buffers[stream];
		if ( !buf || buf == m_pDevice->m_pDummy_vtx_buffer || !m_pDevice->m_streams[stream].m_vtxBuffer )
			continue;
		mtl::VertexField &f = draw.fields[field];
		f.stream = stream;
		f.offset = elem.m_gldecl.m_offset + m_pDevice->m_streams[stream].m_offset;
		f.stride = m_pDevice->m_streams[stream].m_stride;
		switch ( elem.m_gldecl.m_datatype )
		{
			case GL_FLOAT:
				f.format = mtl::kVertexFloat1 + ( elem.m_gldecl.m_nCompCount - 1 );
				break;
			case GL_UNSIGNED_BYTE:
				f.format = elem.m_gldecl.m_normalized ? mtl::kVertexUByte4N : mtl::kVertexUByte4;
				break;
			case GL_SHORT:
				f.format = mtl::kVertexShort2;
				break;
			default:
				f.format = mtl::kVertexMissing;
				break;
		}
		draw.streams[stream] = (mtl::Buffer *)buf->m_metalBuffer;
	}
	draw.indices = (mtl::Buffer *)pIndexBuf->m_metalBuffer;
	draw.indexOffset = (size_t)indices;
	draw.indexCount = count;
	draw.baseVertex = baseVertex;
	draw.primitive = mode;

	for ( int i = 0; i < 16 && i < GLM_SAMPLER_COUNT; i++ )
	{
		const GLMTexSampler &s = m_samplers[i];
		draw.textures[i] = MetalTex( s.m_pBoundTex );
		mtl::SamplerState &out = draw.samplers[i];
		out.addressU = s.m_samp.m_packed.m_addressU;
		out.addressV = s.m_samp.m_packed.m_addressV;
		out.addressW = s.m_samp.m_packed.m_addressW;
		out.minFilter = s.m_samp.m_packed.m_minFilter;
		out.magFilter = s.m_samp.m_packed.m_magFilter;
		out.mipFilter = s.m_samp.m_packed.m_mipFilter;
		// D3D sets a limit on every sampler but selects anisotropic filtering
		// per texture. Metal folds both choices into maxAnisotropy. In
		// particular, plain trilinear must not inherit the per-texture 2x limit.
		out.maxAnisotropy = out.minFilter == D3DTEXF_ANISOTROPIC && out.mipFilter != D3DTEXF_NONE
			? s.m_samp.m_packed.m_maxAniso : 1;
		out.minLod = s.m_samp.m_packed.m_minLOD;
		out.compare = s.m_samp.m_packed.m_compareMode != 0;
		out.srgb = s.m_samp.m_packed.m_srgb != 0;
		out.borderColor = s.m_samp.m_borderColor;
		out.lodBias = s.m_samp.m_lodBias;
	}
	MetalAccess::State( this, draw.state );
	MetalAccess::Targets( this, m_drawingFBO, m_BlendEnableSRGB.GetData().enable != 0 );
	mtl::DrawIndexed( draw );
}

//===============================================================================
// Presenting

void GLMContext::Present( CGLMTex *tex )
{
	ProcessTextureDeletes();
	m_displayParams.m_vsyncEnable = mat_vsync.GetBool();
	mtl::Present( MetalTex( tex ), g_pLauncherMgr->GetWindowRef(), m_displayParams.m_vsyncEnable );
	m_nCurFrame++;
}
