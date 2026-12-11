// Port of Valve's common_vs_fxc.h: registers and helpers every vertex program shares.
// Rules: PORTING.md. HLSL: materialsystem/stdshaders/common_vs_fxc.h.
//
// Registers are macros over the constants argument "c" under their HLSL names. Functions that
// read a register take "constant SourceConstants &c" as their last parameter. Register-name
// macros (SHADER_SPECIFIC_CONST_n, SHADER_SPECIFIC_BOOL_CONST_n, LIGHT_0_POSITION_REG) are the
// register number, for a program's own declarations:
//     const float4 cBaseTexCoordTransform[2] : register( SHADER_SPECIFIC_CONST_0 );
// becomes
//     #define cBaseTexCoordTransform (c.vc + SHADER_SPECIFIC_CONST_0)
#include "common_fxc.metal"

#ifndef COMMON_VS_FXC_H_
#define COMMON_VS_FXC_H_

// Not in the HLSL: Valve's build passes /DSHADER_MODEL_VS_2_0=1 (or _1_1, _3_0) to fxc, and
// this header depends on it. Without it a vs20 program would silently lose ApplyMorph and
// COMPRESSED_VERTS would hit the #error below.
#if !defined( SHADER_MODEL_VS_1_1 ) && !defined( SHADER_MODEL_VS_2_0 ) && !defined( SHADER_MODEL_VS_3_0 )
#error "SHADER_MODEL_VS_2_0 is not defined: Valve's build defines it from the program's label (vs20); define it before including common_vs_fxc.metal"
#endif

// Put global skip commands here. . make sure and check that the appropriate vars are defined
// so these aren't used on the wrong shaders!
// --------------------------------------------------------------------------------
// Ditch all fastpath attemps if we are doing LIGHTING_PREVIEW.
//	SKIP: defined $LIGHTING_PREVIEW && defined $FASTPATH && $LIGHTING_PREVIEW && $FASTPATH
// --------------------------------------------------------------------------------


#ifndef COMPRESSED_VERTS
// Default to no vertex compression
#define COMPRESSED_VERTS 0
#endif

#if ( !defined( SHADER_MODEL_VS_2_0 ) && !defined( SHADER_MODEL_VS_3_0 ) )
#if COMPRESSED_VERTS == 1
#error "Vertex compression is only for DX9 and up!"
#endif
#endif

// We're testing 2 normal compression methods
// One compressed normals+tangents into a SHORT2 each (8 bytes total)
// The other compresses them together, into a single UBYTE4 (4 bytes total)
#define COMPRESSED_NORMALS_SEPARATETANGENTS_SHORT2	0
#define COMPRESSED_NORMALS_COMBINEDTANGENTS_UBYTE4	1
//#define COMPRESSED_NORMALS_TYPE						COMPRESSED_NORMALS_SEPARATETANGENTS_SHORT2
#define COMPRESSED_NORMALS_TYPE					COMPRESSED_NORMALS_COMBINEDTANGENTS_UBYTE4


#define FOGTYPE_RANGE				0
#define FOGTYPE_HEIGHT				1

#define COMPILE_ERROR ( 1/0; )

// -------------------------
// CONSTANTS
// -------------------------

// #pragma def ( vs, c0, 0.0f, 1.0f, 2.0f, 0.5f ): c0 holds literals compiled into Valve's
// shaders, not a value the game sets; nothing reads it by name.

#define cConstants1				(c.vc[1])
#define cOOGamma			cConstants1.x
#define cOverbright			2.0f
#define cOneThird			cConstants1.z
#define cOOOverbright		( 1.0f / 2.0f )


// The g_bLightEnabled registers and g_nLightCountRegister hold the same information regarding
// enabling lights, but callers internal to this file tend to use the loops, while external
// callers will end up using the booleans
#define g_bLightEnabled			(SourceBoolRegisters{c.vb >> 0})	// b0 through b3

#define g_nLightCountRegister	(c.vi[0])							// i0


#define g_nLightCount					g_nLightCountRegister.x

#define cEyePosWaterZ			(c.vc[2])
#define cEyePos			cEyePosWaterZ.xyz

// Only cFlexScale.x is used
// It is a binary value used to switch on/off the addition of the flex delta stream
#define cFlexScale				(c.vc[3])

#define cModelViewProj			(c.vc + 4)		// float4x4, c4 to c7
#define cViewProj				(c.vc + 8)		// float4x4, c8 to c11

// Used to compute projPosZ in shaders without skinning
// Using cModelViewProj with FastClip generates incorrect results
// This is just row two of the non-FastClip cModelViewProj matrix
#define cModelViewProjZ			(c.vc[12])

// More constants working back from the top...
#define cViewProjZ				(c.vc[13])

#define cFogParams				(c.vc[16])
#define cFogEndOverFogRange cFogParams.x
#define cFogOne cFogParams.y
#define cFogMaxDensity cFogParams.z
#define cOOFogRange cFogParams.w

#define cViewModel				(c.vc + 17)		// float4x4, c17 to c20

// float3 arrays: one register per element, use .xyz.
#define cAmbientCubeX			(c.vc + 21)		// [2]: c21, c22
#define cAmbientCubeY			(c.vc + 23)		// [2]: c23, c24
#define cAmbientCubeZ			(c.vc + 25)		// [2]: c25, c26

// SHADER_MODEL_VS_3_0 only: cFlexWeights[512] at c1024 left out.

struct LightInfo
{
	float4 color;						// {xyz} is color	w is light type code (see comment below)
	float4 dir;							// {xyz} is dir		w is light type code
	float4 pos;
	float4 spotParams;
	float4 atten;
};

// w components of color and dir indicate light type:
// 1x - directional
// 01 - spot
// 00 - point

// Four lights x 5 constants each = 20 constants
#define cLightInfo				((constant LightInfo *)(c.vc + 27))	// [4]: c27 to c46
#define LIGHT_0_POSITION_REG					   29

#ifdef SHADER_MODEL_VS_1_1

#define cModulationColor		(c.vc[37])

#define SHADER_SPECIFIC_CONST_0 38
#define SHADER_SPECIFIC_CONST_1 39
#define SHADER_SPECIFIC_CONST_2 40
#define SHADER_SPECIFIC_CONST_3 41
#define SHADER_SPECIFIC_CONST_4 42
#define SHADER_SPECIFIC_CONST_5 43
#define SHADER_SPECIFIC_CONST_6 44
#define SHADER_SPECIFIC_CONST_7 45
#define SHADER_SPECIFIC_CONST_8 46
#define SHADER_SPECIFIC_CONST_9 47
#define SHADER_SPECIFIC_CONST_10 14
#define SHADER_SPECIFIC_CONST_11 15

constant int cModel0Index = 48;
#define cModel					(SourceMatrix4x3Array{c.vc + cModel0Index})	// float4x3 [16]
// last cmodel is c105 for dx80, c214 for dx90

#else // DX9 shaders (vs20 and beyond)

#define cModulationColor		(c.vc[47])

#define SHADER_SPECIFIC_CONST_0 48
#define SHADER_SPECIFIC_CONST_1 49
#define SHADER_SPECIFIC_CONST_2 50
#define SHADER_SPECIFIC_CONST_3 51
#define SHADER_SPECIFIC_CONST_4 52
#define SHADER_SPECIFIC_CONST_5 53
#define SHADER_SPECIFIC_CONST_6 54
#define SHADER_SPECIFIC_CONST_7 55
#define SHADER_SPECIFIC_CONST_8 56
#define SHADER_SPECIFIC_CONST_9 57
#define SHADER_SPECIFIC_CONST_10 14
#define SHADER_SPECIFIC_CONST_11 15

constant int cModel0Index = 58;
#define cModel					(SourceMatrix4x3Array{c.vc + cModel0Index})	// float4x3 [53]
// last cmodel is c105 for dx80, c216 for dx90


#define SHADER_SPECIFIC_BOOL_CONST_0 4
#define SHADER_SPECIFIC_BOOL_CONST_1 5
#define SHADER_SPECIFIC_BOOL_CONST_2 6
#define SHADER_SPECIFIC_BOOL_CONST_3 7
#define SHADER_SPECIFIC_BOOL_CONST_4 8
#define SHADER_SPECIFIC_BOOL_CONST_5 9
#define SHADER_SPECIFIC_BOOL_CONST_6 10
#define SHADER_SPECIFIC_BOOL_CONST_7 11
#endif // vertex shader model constant packing changes


//=======================================================================================
// Methods to decompress vertex normals
//=======================================================================================

//-----------------------------------------------------------------------------------
// Decompress a normal from two-component compressed format
// We expect this data to come from a signed SHORT2 stream in the range of -32768..32767
//
// -32678 and 0 are invalid encodings
// w contains the sign to use in the cross product when generating a binormal
static inline void _DecompressShort2Tangent( float2 inputTangent, thread float4 &outputTangent )
{
	float2 ztSigns		= sign( inputTangent );				// sign bits for z and tangent (+1 or -1)
	float2 xyAbs		= abs(  inputTangent );				// 1..32767
	outputTangent.xy	= (xyAbs - 16384.0f) / 16384.0f;	// x and y
	outputTangent.z		= ztSigns.x * sqrt( saturate( 1.0f - dot( outputTangent.xy, outputTangent.xy ) ) );
	outputTangent.w		= ztSigns.y;
}

//-----------------------------------------------------------------------------------
// Same code as _DecompressShort2Tangent, just one returns a float4, one a float3
static inline void _DecompressShort2Normal( float2 inputNormal, thread float3 &outputNormal )
{
	float4 result;
	_DecompressShort2Tangent( inputNormal, result );
	outputNormal = result.xyz;
}

//-----------------------------------------------------------------------------------
// Decompress normal+tangent together
static inline void _DecompressShort2NormalTangent( float2 inputNormal, float2 inputTangent, thread float3 &outputNormal, thread float4 &outputTangent )
{
	_DecompressShort2Normal(  inputNormal,  outputNormal  );
	_DecompressShort2Tangent( inputTangent, outputTangent );
}

//=======================================================================================
// Decompress a normal and tangent from four-component compressed format
// We expect this data to come from an unsigned UBYTE4 stream in the range of 0..255
// The final vTangent.w contains the sign to use in the cross product when generating a binormal
static inline void _DecompressUByte4NormalTangent( float4 inputNormal,
									thread float3 &outputNormal,   // {nX, nY, nZ}
									thread float4 &outputTangent )   // {tX, tY, tZ, sign of binormal}
{
	float fOne   = 1.0f;

	float4 ztztSignBits	= float4( ( inputNormal - 128.0f ) < 0 );			// sign bits for zs and binormal (1 or 0)  set-less-than (slt) asm instruction
	float4 xyxyAbs		= abs( inputNormal - 128.0f ) - ztztSignBits;		// 0..127
	float4 xyxySignBits	= float4( ( xyxyAbs - 64.0f ) < 0 );				// sign bits for xs and ys (1 or 0)
	float4 normTan		= (abs( xyxyAbs - 64.0f ) - xyxySignBits) / 63.0f;	// abs({nX, nY, tX, tY})
	outputNormal.xy		= normTan.xy;										// abs({nX, nY, __, __})
	outputTangent.xy	= normTan.zw;										// abs({tX, tY, __, __})

	float4 xyxySigns	= 1 - 2*xyxySignBits;								// Convert sign bits to signs
	float4 ztztSigns	= 1 - 2*ztztSignBits;								// ( [1,0] -> [-1,+1] )

	outputNormal.z		= 1.0f - outputNormal.x - outputNormal.y;			// Project onto x+y+z=1
	outputNormal.xyz	= normalize( outputNormal.xyz );					// Normalize onto unit sphere
	outputNormal.xy	   *= xyxySigns.xy;										// Restore x and y signs
	outputNormal.z	   *= ztztSigns.x;										// Restore z sign

	outputTangent.z		= 1.0f - outputTangent.x - outputTangent.y;			// Project onto x+y+z=1
	outputTangent.xyz	= normalize( outputTangent.xyz );					// Normalize onto unit sphere
	outputTangent.xy   *= xyxySigns.zw;										// Restore x and y signs
	outputTangent.z	   *= ztztSigns.z;										// Restore z sign
	outputTangent.w		= ztztSigns.w;										// Binormal sign
}


//-----------------------------------------------------------------------------------
// Decompress just a normal from four-component compressed format (same as above)
// We expect this data to come from an unsigned UBYTE4 stream in the range of 0..255
// [ When compiled, this works out to approximately 17 asm instructions ]
static inline void _DecompressUByte4Normal( float4 inputNormal,
							thread float3 &outputNormal)					// {nX, nY, nZ}
{
	float fOne			= 1.0f;

	float2 ztSigns		= float2( ( inputNormal.xy - 128.0f ) < 0 );		// sign bits for zs and binormal (1 or 0)  set-less-than (slt) asm instruction
	float2 xyAbs		= abs( inputNormal.xy - 128.0f ) - ztSigns;		// 0..127
	float2 xySigns		= float2( ( xyAbs -  64.0f ) < 0 );				// sign bits for xs and ys (1 or 0)
	outputNormal.xy		= ( abs( xyAbs - 64.0f ) - xySigns ) / 63.0f;	// abs({nX, nY})

	outputNormal.z		= 1.0f - outputNormal.x - outputNormal.y;		// Project onto x+y+z=1
	outputNormal.xyz	= normalize( outputNormal.xyz );				// Normalize onto unit sphere

	outputNormal.xy	   *= lerp( float2( fOne ), float2( -fOne ), xySigns   );	// Restore x and y signs
	outputNormal.z	   *= lerp( fOne,  -fOne,  ztSigns.x );				// Restore z sign
}


static inline void DecompressVertex_Normal( float4 inputNormal, thread float3 &outputNormal )
{
	if ( COMPRESSED_VERTS == 1 )
	{
		if ( COMPRESSED_NORMALS_TYPE == COMPRESSED_NORMALS_SEPARATETANGENTS_SHORT2 )
		{
			_DecompressShort2Normal( inputNormal.xy, outputNormal );
		}
		else // ( COMPRESSED_NORMALS_TYPE == COMPRESSED_NORMALS_COMBINEDTANGENTS_UBYTE4 )
		{
			_DecompressUByte4Normal( inputNormal, outputNormal );
		}
	}
	else
	{
		outputNormal = inputNormal.xyz;
	}
}

static inline void DecompressVertex_NormalTangent( float4 inputNormal,  float4 inputTangent, thread float3 &outputNormal, thread float4 &outputTangent )
{
	if ( COMPRESSED_VERTS == 1 )
	{
		if ( COMPRESSED_NORMALS_TYPE == COMPRESSED_NORMALS_SEPARATETANGENTS_SHORT2 )
		{
			_DecompressShort2NormalTangent( inputNormal.xy, inputTangent.xy, outputNormal, outputTangent );
		}
		else // ( COMPRESSED_NORMALS_TYPE == COMPRESSED_NORMALS_COMBINEDTANGENTS_UBYTE4 )
		{
			_DecompressUByte4NormalTangent( inputNormal, outputNormal, outputTangent );
		}
	}
	else
	{
		outputNormal  = inputNormal.xyz;
		outputTangent = inputTangent;
	}
}


// SHADER_MODEL_VS_3_0 only: SampleMorphDelta and SampleMorphDelta2 (vertex texture morphs) left out.


#if ( defined( SHADER_MODEL_VS_2_0 ) || defined( SHADER_MODEL_VS_3_0 ) )

//-----------------------------------------------------------------------------
// Method to apply morphs
//-----------------------------------------------------------------------------
static inline bool ApplyMorph( float3 vPosFlex, thread float3 &vPosition, constant SourceConstants &c )
{
	// Flexes coming in from a separate stream
	float3 vPosDelta = vPosFlex.xyz * cFlexScale.x;
	vPosition.xyz += vPosDelta;
	return true;
}

static inline bool ApplyMorph( float3 vPosFlex, float3 vNormalFlex, thread float3 &vPosition, thread float3 &vNormal, constant SourceConstants &c )
{
	// Flexes coming in from a separate stream
	float3 vPosDelta = vPosFlex.xyz * cFlexScale.x;
	float3 vNormalDelta = vNormalFlex.xyz * cFlexScale.x;
	vPosition.xyz += vPosDelta;
	vNormal       += vNormalDelta;
	return true;
}

static inline bool ApplyMorph( float3 vPosFlex, float3 vNormalFlex,
	thread float3 &vPosition, thread float3 &vNormal, thread float3 &vTangent, constant SourceConstants &c )
{
	// Flexes coming in from a separate stream
	float3 vPosDelta = vPosFlex.xyz * cFlexScale.x;
	float3 vNormalDelta = vNormalFlex.xyz * cFlexScale.x;
	vPosition.xyz += vPosDelta;
	vNormal       += vNormalDelta;
	vTangent.xyz  += vNormalDelta;
	return true;
}

static inline bool ApplyMorph( float4 vPosFlex, float3 vNormalFlex,
	thread float3 &vPosition, thread float3 &vNormal, thread float3 &vTangent, thread float &flWrinkle, constant SourceConstants &c )
{
	// Flexes coming in from a separate stream
	float3 vPosDelta = vPosFlex.xyz * cFlexScale.x;
	float3 vNormalDelta = vNormalFlex.xyz * cFlexScale.x;
	flWrinkle = vPosFlex.w * cFlexScale.y;
	vPosition.xyz += vPosDelta;
	vNormal       += vNormalDelta;
	vTangent.xyz  += vNormalDelta;
	return true;
}

#endif // defined( SHADER_MODEL_VS_2_0 ) || defined( SHADER_MODEL_VS_3_0 )


// SHADER_MODEL_VS_3_0 only: the ApplyMorph overloads that sample a morph texture
// (MORPHING, DECAL) left out.


static inline float RangeFog( const float3 projPos, constant SourceConstants &c )
{
	return max( cFogMaxDensity, ( -projPos.z * cOOFogRange + cFogEndOverFogRange ) );
}

static inline float WaterFog( const float3 worldPos, const float3 projPos, constant SourceConstants &c )
{
	float4 tmp;

	tmp.xy = cEyePosWaterZ.wz - worldPos.z;

	// tmp.x is the distance from the water surface to the vert
	// tmp.y is the distance from the eye position to the vert

	// if $tmp.x < 0, then set it to 0
	// This is the equivalent of moving the vert to the water surface if it's above the water surface

	tmp.x = max( 0.0f, tmp.x );

	// $tmp.w = $tmp.x / $tmp.y
	tmp.w = tmp.x / tmp.y;

	tmp.w *= projPos.z;

	// $tmp.w is now the distance that we see through water.

	return max( cFogMaxDensity, ( -tmp.w * cOOFogRange + cFogOne ) );
}

// _X360 only: the early "return 1.0f" (360 only does pixel fog) left out of both CalcFogs.
// SHADERMODEL_VS_2_0 (sic, no underscore after SHADER) is never defined by Valve's build, so
// the vertex shader computes WaterFog; kept as the HLSL has it.
static inline float CalcFog( const float3 worldPos, const float3 projPos, const int fogType, constant SourceConstants &c )
{
	if( fogType == FOGTYPE_RANGE )
	{
		return RangeFog( projPos, c );
	}
	else
	{
#if SHADERMODEL_VS_2_0 == 1
		// We do this work in the pixel shader in dx9, so don't do any fog here.
		return 1.0f;
#else
		return WaterFog( worldPos, projPos, c );
#endif
	}
}

static inline float CalcFog( const float3 worldPos, const float3 projPos, const bool bWaterFog, constant SourceConstants &c )
{
	float flFog;
	if( !bWaterFog )
	{
		flFog = RangeFog( projPos, c );
	}
	else
	{
#if SHADERMODEL_VS_2_0 == 1
		// We do this work in the pixel shader in dx9, so don't do any fog here.
		flFog = 1.0f;
#else
		flFog = WaterFog( worldPos, projPos, c );
#endif
	}

	return flFog;
}

static inline float4 DecompressBoneWeights( const float4 weights )
{
	float4 result = weights;

	if ( COMPRESSED_VERTS )
	{
		// Decompress from SHORT2 to float. In our case, [-1, +32767] -> [0, +1]
		// NOTE: we add 1 here so we can divide by 32768 - which is exact (divide by 32767 is not).
		//       This avoids cracking between meshes with different numbers of bone weights.
		//       We use SHORT2 instead of SHORT2N for a similar reason - the GPU's conversion
		//       from [-32768,+32767] to [-1,+1] is imprecise in the same way.
		result += 1;
		result /= 32768;
	}

	return result;
}

// In the three skinning functions an HLSL float4x3 is three float4 columns (see mul4x3 in
// common_fxc.metal): mat1..mat3 point at the bone registers, blendMatrix is a local float4[3],
// and "mat1 * weights[0] + mat2 * weights[1] + mat3 * weights[2]" is written per column.
// _X360 only: the int3 bone index path and [isolate] left out.
static inline void SkinPosition( bool bSkinning, const float4 modelPos,
                   const float4 boneWeights, float4 fBoneIndices,
				   thread float3 &worldPos, constant SourceConstants &c )
{
	int3 boneIndices = D3DCOLORtoUBYTE4( fBoneIndices ).xyz;

	{
		if ( !bSkinning )
		{
			worldPos = mul4x3( modelPos, cModel[0] );
		}
		else // skinning - always three bones
		{
			constant float4 *mat1 = cModel[boneIndices[0]];
			constant float4 *mat2 = cModel[boneIndices[1]];
			constant float4 *mat3 = cModel[boneIndices[2]];

			float3 weights = DecompressBoneWeights( boneWeights ).xyz;
			weights[2] = 1 - (weights[0] + weights[1]);

			float4 blendMatrix[3];
			blendMatrix[0] = mat1[0] * weights[0] + mat2[0] * weights[1] + mat3[0] * weights[2];
			blendMatrix[1] = mat1[1] * weights[0] + mat2[1] * weights[1] + mat3[1] * weights[2];
			blendMatrix[2] = mat1[2] * weights[0] + mat2[2] * weights[1] + mat3[2] * weights[2];
			worldPos = mul4x3( modelPos, blendMatrix );
		}
	}
}

static inline void SkinPositionAndNormal( bool bSkinning, const float4 modelPos, const float3 modelNormal,
                            const float4 boneWeights, float4 fBoneIndices,
						    thread float3 &worldPos, thread float3 &worldNormal, constant SourceConstants &c )
{
	{

		int3 boneIndices = D3DCOLORtoUBYTE4( fBoneIndices ).xyz;

		if ( !bSkinning )
		{
			worldPos = mul4x3( modelPos, cModel[0] );
			worldNormal = mul3x3( modelNormal, cModel[0] );
		}
		else // skinning - always three bones
		{
			constant float4 *mat1 = cModel[boneIndices[0]];
			constant float4 *mat2 = cModel[boneIndices[1]];
			constant float4 *mat3 = cModel[boneIndices[2]];

			float3 weights = DecompressBoneWeights( boneWeights ).xyz;
			weights[2] = 1 - (weights[0] + weights[1]);

			float4 blendMatrix[3];
			blendMatrix[0] = mat1[0] * weights[0] + mat2[0] * weights[1] + mat3[0] * weights[2];
			blendMatrix[1] = mat1[1] * weights[0] + mat2[1] * weights[1] + mat3[1] * weights[2];
			blendMatrix[2] = mat1[2] * weights[0] + mat2[2] * weights[1] + mat3[2] * weights[2];
			worldPos = mul4x3( modelPos, blendMatrix );
			worldNormal = mul3x3( modelNormal, blendMatrix );
		}

	} // end [isolate]
}

// Is it worth keeping SkinPosition and SkinPositionAndNormal around since the optimizer
// gets rid of anything that isn't used?
static inline void SkinPositionNormalAndTangentSpace(
							bool bSkinning,
						    const float4 modelPos, const float3 modelNormal,
							const float4 modelTangentS,
                            const float4 boneWeights, float4 fBoneIndices,
						    thread float3 &worldPos, thread float3 &worldNormal,
							thread float3 &worldTangentS, thread float3 &worldTangentT, constant SourceConstants &c )
{
	int3 boneIndices = D3DCOLORtoUBYTE4( fBoneIndices ).xyz;

	{
		if ( !bSkinning )
		{
			worldPos = mul4x3( modelPos, cModel[0] );
			worldNormal = mul3x3( modelNormal, cModel[0] );
			worldTangentS = mul3x3( modelTangentS.xyz, cModel[0] );
		}
		else // skinning - always three bones
		{
			constant float4 *mat1 = cModel[boneIndices[0]];
			constant float4 *mat2 = cModel[boneIndices[1]];
			constant float4 *mat3 = cModel[boneIndices[2]];

			float3 weights = DecompressBoneWeights( boneWeights ).xyz;
			weights[2] = 1 - (weights[0] + weights[1]);

			float4 blendMatrix[3];
			blendMatrix[0] = mat1[0] * weights[0] + mat2[0] * weights[1] + mat3[0] * weights[2];
			blendMatrix[1] = mat1[1] * weights[0] + mat2[1] * weights[1] + mat3[1] * weights[2];
			blendMatrix[2] = mat1[2] * weights[0] + mat2[2] * weights[1] + mat3[2] * weights[2];
			worldPos = mul4x3( modelPos, blendMatrix );
			worldNormal = mul3x3( modelNormal, blendMatrix );
			worldTangentS = mul3x3( modelTangentS.xyz, blendMatrix );
		}
		worldTangentT = cross( worldNormal, worldTangentS ) * modelTangentS.w;
	}
}


//-----------------------------------------------------------------------------
// Lighting helper functions
//-----------------------------------------------------------------------------

static inline float3 AmbientLight( const float3 worldNormal, constant SourceConstants &c )
{
	float3 nSquared = worldNormal * worldNormal;
	int3 isNegative = int3( worldNormal < 0.0 );
	float3 linearColor;
	linearColor = nSquared.x * cAmbientCubeX[isNegative.x].xyz +
	              nSquared.y * cAmbientCubeY[isNegative.y].xyz +
	              nSquared.z * cAmbientCubeZ[isNegative.z].xyz;
	return linearColor;
}

// The following "internal" routines are called "privately" by other routines in this file which
// handle the particular flavor of vs20 control flow appropriate to the original caller
static inline float VertexAttenInternal( const float3 worldPos, int lightNum, constant SourceConstants &c )
{
	float result = 0.0f;

	// Get light direction
	float3 lightDir = cLightInfo[lightNum].pos.xyz - worldPos;

	// Get light distance squared.
	float lightDistSquared = dot( lightDir, lightDir );

	// Get 1/lightDistance
	float ooLightDist = rsqrt( lightDistSquared );

	// Normalize light direction
	lightDir *= ooLightDist;

	float3 vDist;
	// _X360 only: the written-out dst() left out.
	{
		vDist = dst( float4( lightDistSquared ), float4( ooLightDist ) ).xyz;
	}

	float flDistanceAtten = 1.0f / dot( cLightInfo[lightNum].atten.xyz, vDist );

	// Spot attenuation
	float flCosTheta = dot( cLightInfo[lightNum].dir.xyz, -lightDir );
	float flSpotAtten = (flCosTheta - cLightInfo[lightNum].spotParams.z) * cLightInfo[lightNum].spotParams.w;
	flSpotAtten = max( 0.0001f, flSpotAtten );
	flSpotAtten = pow( flSpotAtten, cLightInfo[lightNum].spotParams.x );
	flSpotAtten = saturate( flSpotAtten );

	// Select between point and spot
	float flAtten = lerp( flDistanceAtten, flDistanceAtten * flSpotAtten, cLightInfo[lightNum].dir.w );

	// Select between above and directional (no attenuation)
	result = lerp( flAtten, 1.0f, cLightInfo[lightNum].color.w );

	return result;
}

static inline float CosineTermInternal( const float3 worldPos, const float3 worldNormal, int lightNum, bool bHalfLambert, constant SourceConstants &c )
{
	// Calculate light direction assuming this is a point or spot
	float3 lightDir = normalize( cLightInfo[lightNum].pos.xyz - worldPos );

	// Select the above direction or the one in the structure, based upon light type
	lightDir = lerp( lightDir, -cLightInfo[lightNum].dir.xyz, cLightInfo[lightNum].color.w );

	// compute N dot L
	float NDotL = dot( worldNormal, lightDir );

	if ( !bHalfLambert )
	{
		NDotL = max( 0.0f, NDotL );
	}
	else	// Half-Lambert
	{
		NDotL = NDotL * 0.5 + 0.5;
		NDotL = NDotL * NDotL;
	}
	return NDotL;
}

// This routine uses booleans to do early-outs and is meant to be called by routines OUTSIDE of this file
static inline float GetVertexAttenForLight( const float3 worldPos, int lightNum, bool bUseStaticControlFlow, constant SourceConstants &c )
{
	float result = 0.0f;

	// Direct3D uses static control flow but OpenGL currently does not
	if ( bUseStaticControlFlow )
	{
		if ( g_bLightEnabled[lightNum] )
		{
			result = VertexAttenInternal( worldPos, lightNum, c );
		}
	}
	else // OpenGL non-static-control-flow path
	{
		result = VertexAttenInternal( worldPos, lightNum, c );
	}

	return result;
}

static inline float3 DoLightInternal( const float3 worldPos, const float3 worldNormal, int lightNum, bool bHalfLambert, constant SourceConstants &c )
{
	return cLightInfo[lightNum].color.xyz *
		CosineTermInternal( worldPos, worldNormal, lightNum, bHalfLambert, c ) *
		VertexAttenInternal( worldPos, lightNum, c );
}

static inline float3 DoLighting( const float3 worldPos, const float3 worldNormal,
				   const float3 staticLightingColor, const bool bStaticLight,
				   const bool bDynamicLight, bool bHalfLambert, constant SourceConstants &c )
{
	float3 linearColor = float3( 0.0f, 0.0f, 0.0f );

	if( bStaticLight )			// Static light
	{
		float3 col = staticLightingColor * cOverbright;
		// _X360 only: "col * col" left out.
		linearColor += GammaToLinear( col );
	}

	if( bDynamicLight )			// Dynamic light
	{
		for (int i = 0; i < g_nLightCount; i++)
		{
			linearColor += DoLightInternal( worldPos, worldNormal, i, bHalfLambert, c );
		}
	}

	if( bDynamicLight )
	{
		linearColor += AmbientLight( worldNormal, c ); //ambient light is already remapped
	}

	return linearColor;
}

static inline float3 DoLightingUnrolled( const float3 worldPos, const float3 worldNormal,
				  const float3 staticLightingColor, const bool bStaticLight,
				  const bool bDynamicLight, bool bHalfLambert, const int nNumLights, constant SourceConstants &c )
{
	float3 linearColor = float3( 0.0f, 0.0f, 0.0f );

	if( bStaticLight )			// Static light
	{
		linearColor += GammaToLinear( staticLightingColor * cOverbright );
	}

	if( bDynamicLight )			// Ambient light
	{
		if ( nNumLights >= 1 )
			linearColor += DoLightInternal( worldPos, worldNormal, 0, bHalfLambert, c );
		if ( nNumLights >= 2 )
			linearColor += DoLightInternal( worldPos, worldNormal, 1, bHalfLambert, c );
		if ( nNumLights >= 3 )
			linearColor += DoLightInternal( worldPos, worldNormal, 2, bHalfLambert, c );
		if ( nNumLights >= 4 )
			linearColor += DoLightInternal( worldPos, worldNormal, 3, bHalfLambert, c );
	}

	if( bDynamicLight )
	{
		linearColor += AmbientLight( worldNormal, c ); //ambient light is already remapped
	}

	return linearColor;
}

static inline int4 FloatToInt( float4 floats )
{
	return D3DCOLORtoUBYTE4( floats.zyxw / 255.001953125 );
}

static inline float2 ComputeSphereMapTexCoords( float3 reflectionVector, constant SourceConstants &c )
{
	// transform reflection vector into view space
	reflectionVector = mul3x3( reflectionVector, cViewModel );

	// generate <rx ry rz+1>
	float3 tmp = float3( reflectionVector.x, reflectionVector.y, reflectionVector.z + 1.0f );

	// find 1 / len
	float ooLen = dot( tmp, tmp );
	ooLen = 1.0f / sqrt( ooLen );

	// tmp = tmp/|tmp| + 1
	tmp.xy = ooLen * tmp.xy + 1.0f;

	return tmp.xy * 0.5f;
}


#define DEFORMATION_CLAMP_TO_BOX_IN_WORLDSPACE 1
							// minxyz.minsoftness / maxxyz.maxsoftness
static inline float3 ApplyDeformation( float3 worldpos, int deftype, float4 defparms0, float4 defparms1,
						 float4 defparms2, float4 defparms3 )
{
	float3 ret = worldpos;
	if ( deftype == DEFORMATION_CLAMP_TO_BOX_IN_WORLDSPACE )
	{
		ret=max( ret, defparms2.xyz );
		ret=min( ret, defparms3.xyz );
	}

	return ret;
}


#endif //#ifndef COMMON_VS_FXC_H_
