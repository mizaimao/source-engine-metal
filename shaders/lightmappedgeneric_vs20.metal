//	STATIC: "ENVMAP_MASK"				"0..1"
//	STATIC: "TANGENTSPACE"				"0..1"
//  STATIC: "BUMPMAP"					"0..1"
//  STATIC: "DIFFUSEBUMPMAP"			"0..1"
//  STATIC: "VERTEXCOLOR"				"0..1"
//  STATIC: "VERTEXALPHATEXBLENDFACTOR"	"0..1"
//  STATIC: "RELIEF_MAPPING"            "0..0"
//  STATIC: "SEAMLESS"                  "0..1"
//  STATIC: "BUMPMASK"                  "0..1"
//	STATIC: "FLASHLIGHT"				"0..1"	[XBOX]

//  DYNAMIC: "FASTPATH"					"0..1"
//	DYNAMIC: "DOWATERFOG"				"0..1"
//  DYNAMIC: "LIGHTING_PREVIEW"			"0..1"	[PC]
//  DYNAMIC: "LIGHTING_PREVIEW"			"0..0"	[XBOX]

// Port of lightmappedgeneric_vs20.fxc. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/lightmappedgeneric_vs20.fxc.
// The SKIP lines of the .fxc are not needed (PORTING.md rule 1).

// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; the loader does not (yet).
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

constant int g_FogType						= DOWATERFOG;
constant bool g_UseSeparateEnvmapMask		= ENVMAP_MASK;
constant bool g_bTangentSpace				= TANGENTSPACE;
constant bool g_bBumpmap					= BUMPMAP;
constant bool g_bBumpmapDiffuseLighting		= DIFFUSEBUMPMAP;
constant bool g_bVertexColor				= VERTEXCOLOR;
constant bool g_bVertexAlphaTexBlendFactor	= VERTEXALPHATEXBLENDFACTOR;
constant bool g_BumpMask					= BUMPMASK;

#if SEAMLESS
#define SeamlessScale							(c.vc[SHADER_SPECIFIC_CONST_0])
#define SEAMLESS_SCALE (SeamlessScale.x)
#else
#define cBaseTexCoordTransform					(c.vc + SHADER_SPECIFIC_CONST_0)	// float4 [2]
#define cDetailOrBumpTexCoordTransform			(c.vc + SHADER_SPECIFIC_CONST_2)	// float4 [2]
#endif
// This should be identity if we are bump mapping, otherwise we'll screw up the lightmapTexCoordOffset.
#define cEnvmapMaskTexCoordTransform			(c.vc + SHADER_SPECIFIC_CONST_4)	// float4 [2]
#define g_FlashlightWorldToTexture				(c.vc + SHADER_SPECIFIC_CONST_6)	// float4x4
#define cBlendMaskTexCoordTransform				(c.vc + SHADER_SPECIFIC_CONST_10)	// float4 [2], not contiguous with the rest!

// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	float3 vPos;						// POSITION
	float4 vNormal;						// NORMAL
	float2 vBaseTexCoord;				// TEXCOORD0
	float2 vLightmapTexCoord;			// TEXCOORD1
	float2 vLightmapTexCoordOffset;		// TEXCOORD2
	float3 vTangentS;					// TANGENT
	float3 vTangentT;					// BINORMAL
	float4 vColor;						// COLOR0
};

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6). The FOG output is
// left out (rule 6).
//
// tangentSpaceTranspose is an HLSL float3x3 at TEXCOORD5 to TEXCOORD7. Valve compiles with no
// packing flag (shadercompile's D3DXCompileShaderFromFile, flags 0), and D3DX packs matrices
// column-major "on input and output from the shader" by default (d3dx9shader.h), so each of the
// three registers holds one column: TEXCOORD5 = ( row0.x, row1.x, row2.x ) and so on. The pixel
// program reads it the same way.
struct VS_OUTPUT
{
	float4 projPos [[position]];

#if SEAMLESS
	float4 SeamlessTexCoord [[user(TEXCOORD0)]];					// float3: x y z
	float4 detailOrBumpAndEnvmapMaskTexCoord [[user(TEXCOORD1)]];	// envmap mask
#else
	float4 baseTexCoord [[user(TEXCOORD0)]];						// float2
	// detail textures and bumpmaps are mutually exclusive so that we have enough texcoords.
#if RELIEF_MAPPING
	float4 TangentSpaceViewRay [[user(TEXCOORD1)]];					// float3
#else
	float4 detailOrBumpAndEnvmapMaskTexCoord [[user(TEXCOORD1)]];
#endif
#endif
	float4 lightmapTexCoord1And2 [[user(TEXCOORD2)]];
	float4 lightmapTexCoord3 [[user(TEXCOORD3)]];			// and basetexcoord*mask_scale
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];

#if TANGENTSPACE || (LIGHTING_PREVIEW) || defined( _X360 )
	float4 tangentSpaceTranspose0 [[user(TEXCOORD5)]];		// float3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1 [[user(TEXCOORD6)]];		// column 1
	float4 tangentSpaceTranspose2 [[user(TEXCOORD7)]];		// column 2
#endif

	float4 vertexColor [[user(COLOR0)]];					// in seamless, r g b = blend weights
	float4 vertexBlendX_fogFactorW [[user(COLOR1)]];

	// _X360 only: the FLASHLIGHT iterators flashlightSpacePos (TEXCOORD8) and vProjPos (TEXCOORD9)
	// left out.
};

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	const VS_INPUT v = {
		sourceVertex.position.xyz, sourceVertex.normal, sourceVertex.texcoord[0].xy,
		sourceVertex.texcoord[1].xy, sourceVertex.texcoord[2].xy, sourceVertex.tangent.xyz,
		sourceVertex.binormal.xyz, sourceVertex.color
	};

	VS_OUTPUT o = {};

	float3 vObjNormal;
	DecompressVertex_Normal( v.vNormal, vObjNormal );

	float3 worldPos = mul4x3( float4( v.vPos, 1 ), cModel[0] );

	float4 vProjPos = mul4x4( float4( v.vPos, 1 ), cModelViewProj );
	o.projPos = vProjPos;
	vProjPos.z = dot( float4( v.vPos, 1 ), cModelViewProjZ );

	o.worldPos_projPosZ = float4( worldPos, vProjPos.z );

	float3 worldNormal = mul3x3( vObjNormal, cModel[0] );

#if TANGENTSPACE || (LIGHTING_PREVIEW) || defined( _X360 )
	float3 worldTangentS = mul3x3( v.vTangentS, cModel[0] );
	float3 worldTangentT = mul3x3( v.vTangentT, cModel[0] );

	// The HLSL writes the rows of o.tangentSpaceTranspose; they are collected here and stored as
	// columns below (see VS_OUTPUT).
	float3 tangentSpaceTranspose[3];

	#if SEAMLESS && BUMPMAP && defined( _X360 )
		float3 n = normalize( worldNormal );
		float3 n2 = n * n;           // sums to 1.

		tangentSpaceTranspose[0] = normalize( float3( n2.y + n2.z, 0.0f, n2.x ) );
		tangentSpaceTranspose[1] = normalize( float3( 0.0f, n2.x + n2.z, n2.y ) );
		tangentSpaceTranspose[2] = worldNormal;
	#else
		tangentSpaceTranspose[0] = worldTangentS;
		tangentSpaceTranspose[1] = worldTangentT;
		tangentSpaceTranspose[2] = worldNormal;
	#endif

	o.tangentSpaceTranspose0 = float4( tangentSpaceTranspose[0].x, tangentSpaceTranspose[1].x, tangentSpaceTranspose[2].x, 0.0f );
	o.tangentSpaceTranspose1 = float4( tangentSpaceTranspose[0].y, tangentSpaceTranspose[1].y, tangentSpaceTranspose[2].y, 0.0f );
	o.tangentSpaceTranspose2 = float4( tangentSpaceTranspose[0].z, tangentSpaceTranspose[1].z, tangentSpaceTranspose[2].z, 0.0f );

#endif

	float3 worldVertToEyeVector = VSHADER_VECT_SCALE * (cEyePos - worldPos);
	(void)worldVertToEyeVector;	// unused, as in the HLSL

#if SEAMLESS
	{
		// we need to fill in the texture coordinate projections
		o.SeamlessTexCoord.xyz = SEAMLESS_SCALE*worldPos;
	}
#else
	{
		if (FASTPATH)
		{
			o.baseTexCoord.xy = v.vBaseTexCoord;
		}
		else
		{
			// HLSL dot( float2, float4 ): the float4 is truncated to .xy
			o.baseTexCoord.x = dot( v.vBaseTexCoord, cBaseTexCoordTransform[0].xy ) + cBaseTexCoordTransform[0].w;
			o.baseTexCoord.y = dot( v.vBaseTexCoord, cBaseTexCoordTransform[1].xy ) + cBaseTexCoordTransform[1].w;
		}
#if ( RELIEF_MAPPING == 0 )
		{
            // calculate detailorbumptexcoord
			if ( FASTPATH )
				o.detailOrBumpAndEnvmapMaskTexCoord.xy = v.vBaseTexCoord.xy;
			else
			{
				o.detailOrBumpAndEnvmapMaskTexCoord.x = dot( v.vBaseTexCoord, cDetailOrBumpTexCoordTransform[0].xy ) + cDetailOrBumpTexCoordTransform[0].w;
				o.detailOrBumpAndEnvmapMaskTexCoord.y = dot( v.vBaseTexCoord, cDetailOrBumpTexCoordTransform[1].xy ) + cDetailOrBumpTexCoordTransform[1].w;
			}
		}
#endif
	}
#endif
	if ( FASTPATH )
	{
		o.lightmapTexCoord3.zw = v.vBaseTexCoord;
	}
	else
	{
		o.lightmapTexCoord3.z = dot( v.vBaseTexCoord, cBlendMaskTexCoordTransform[0].xy ) + cBlendMaskTexCoordTransform[0].w;
		o.lightmapTexCoord3.w = dot( v.vBaseTexCoord, cBlendMaskTexCoordTransform[1].xy ) + cBlendMaskTexCoordTransform[1].w;
	}

	//  compute lightmap coordinates
	if( g_bBumpmap && g_bBumpmapDiffuseLighting )
	{
		o.lightmapTexCoord1And2.xy = v.vLightmapTexCoord + v.vLightmapTexCoordOffset;

		float2 lightmapTexCoord2 = o.lightmapTexCoord1And2.xy + v.vLightmapTexCoordOffset;
		float2 lightmapTexCoord3 = lightmapTexCoord2 + v.vLightmapTexCoordOffset;

		// reversed component order
		o.lightmapTexCoord1And2.w = lightmapTexCoord2.x;
		o.lightmapTexCoord1And2.z = lightmapTexCoord2.y;

		o.lightmapTexCoord3.xy = lightmapTexCoord3;
	}
	else
	{
		o.lightmapTexCoord1And2.xy = v.vLightmapTexCoord;
	}

#if ( RELIEF_MAPPING == 0)
	if( g_UseSeparateEnvmapMask || g_BumpMask )
	{
		// reversed component order
#	if FASTPATH
		o.detailOrBumpAndEnvmapMaskTexCoord.wz = v.vBaseTexCoord.xy;
#	else
		o.detailOrBumpAndEnvmapMaskTexCoord.w = dot( v.vBaseTexCoord, cEnvmapMaskTexCoordTransform[0].xy ) + cEnvmapMaskTexCoordTransform[0].w;
		o.detailOrBumpAndEnvmapMaskTexCoord.z = dot( v.vBaseTexCoord, cEnvmapMaskTexCoordTransform[1].xy ) + cEnvmapMaskTexCoordTransform[1].w;
#	endif
	}
#endif

	// HLSL passes the float4 vProjPos to a float3 parameter (truncated to .xyz) and assigns the
	// float result to a float4 (replicated).
	o.vertexBlendX_fogFactorW = float4( CalcFog( worldPos, vProjPos.xyz, g_FogType, c ) );
	// o.fog (FOG) left out: rule 6.

	if (!g_bVertexColor)
	{
		o.vertexColor = float4( 1.0f, 1.0f, 1.0f, cModulationColor.a );
	}
	else
	{
#if FASTPATH
		o.vertexColor = v.vColor;
#else
		if ( g_bVertexAlphaTexBlendFactor )
		{
			o.vertexColor.rgb = v.vColor.rgb;
			o.vertexColor.a = cModulationColor.a;
		}
		else
		{
			o.vertexColor = v.vColor;
			o.vertexColor.a *= cModulationColor.a;
		}
#endif
	}
#if SEAMLESS
	// compute belnd weights in rgb
	float3 vNormal=normalize( worldNormal );
	o.vertexColor.xyz = vNormal * vNormal;           // sums to 1.
#endif

// On 360, we have extra iterators and can fold the flashlight into this shader
#if defined( _X360 )
	#if FLASHLIGHT
	#error "_X360 only: the FLASHLIGHT iterators flashlightSpacePos and vProjPos are not ported"
	#endif
#endif

	if ( g_bVertexAlphaTexBlendFactor )
	{
		o.vertexBlendX_fogFactorW.r = v.vColor.a;
	}

	// Rule 7: ToGL passes COLOR0 and COLOR1 through OpenGL's clamped vertex colors.
	o.vertexColor = saturate( o.vertexColor );
	o.vertexBlendX_fogFactorW = saturate( o.vertexBlendX_fogFactorW );

	return o;
}
