// Port of Valve's common_fxc.h, with what it pulls in from common_pragmas.h and
// common_hlsl_cpp_consts.h. Shared by vertex and pixel files.
// Rules: PORTING.md. HLSL: materialsystem/stdshaders/common_fxc.h.
#include "source_common.metal"

#ifndef COMMON_FXC_H_
#define COMMON_FXC_H_

// ---------------------------------------------------------------------------------------------
// common_pragmas.h: only fxc warning pragmas; nothing to port.
//
// Valve's build passes /DSHADER_MODEL_<model>=1 for every program (fxc_prep.pl), and these
// headers branch on it (SHADER_MODEL_VS_2_0, SHADER_MODEL_PS_2_0, SHADER_MODEL_PS_2_B ...).
// common_vs_fxc.metal and common_ps_fxc.metal stop with #error when none is defined.
// ---------------------------------------------------------------------------------------------

// ---------------------------------------------------------------------------------------------
// common_hlsl_cpp_consts.h
// ---------------------------------------------------------------------------------------------
#ifdef NV3X
  #define PSHADER_VECT_SCALE 20.0
  #define VSHADER_VECT_SCALE (1.0 / (PSHADER_VECT_SCALE) )
#else
  #define PSHADER_VECT_SCALE 1.0
  #define VSHADER_VECT_SCALE 1.0
#endif

// GR - HDR luminance maps to 0..n range
#define MAX_HDR_OVERBRIGHT 16.0f

// Pixel register numbers (c29, c30).
#define LINEAR_FOG_COLOR 29
#define TONE_MAPPING_SCALE_PSH_CONSTANT 30

// ---------------------------------------------------------------------------------------------
// Register access helpers (not in the HLSL; MSL has no register-bound globals).
// ---------------------------------------------------------------------------------------------

// HLSL "const bool name[n] : register(bN)": name[i] is bit N + i of c.vb or c.pb.
//     #define g_bLightEnabled (SourceBoolRegisters{c.vb >> 0})
struct SourceBoolRegisters {
    uint bits;
    bool operator[](int n) const { return ((bits >> n) & 1u) != 0u; }
};

// HLSL "const float4x3 name[n] : register(cN)": each float4x3 takes three registers, one per
// column, so name[i] here is a pointer to its three column registers, for mul4x3 and mul3x3.
//     #define cModel (SourceMatrix4x3Array{c.vc + 58})
struct SourceMatrix4x3Array {
    constant float4 *base;
    constant float4 *operator[](int i) const { return base + 3 * i; }
};

// ---------------------------------------------------------------------------------------------
// HLSL intrinsics that MSL lacks, as Direct3D defines them.
// ---------------------------------------------------------------------------------------------

// dst(): (1, src0.y * src1.y, src0.z, src1.w).
static inline float4 dst(float4 src0, float4 src1) {
    return float4(1.0f, src0.y * src1.y, src0.z, src1.w);
}

// D3DCOLORtoUBYTE4(): (int4)(x.zyxw * 255.001953).
static inline int4 D3DCOLORtoUBYTE4(float4 x) {
    return int4(x.zyxw * 255.001953f);
}

// ---------------------------------------------------------------------------------------------
// common_fxc.h
// ---------------------------------------------------------------------------------------------

// PORTING.md rule 10: HALF types are float. HALF3x3, HALF3x4 and HALF4x3 are left out on
// purpose: MSL matrix types are column-major and HLSL's are not, so a port writes the dot
// products out instead (rule 4).
#ifdef NV3X
#	error "NV3X (GeForce FX half-precision path) is not ported"
#else
#	define HALF float
#	define HALF2 float2
#	define HALF3 float3
#	define HALF4 float4
#	define HALF_CONSTANT( _constant )	_constant
#endif

// This is where all common code for both vertex and pixel shaders.
#define OO_SQRT_3 0.57735025882720947f
constant HALF3 bumpBasis[3] = {
	HALF3( 0.81649661064147949f, 0.0f, OO_SQRT_3 ),
	HALF3(  -0.40824833512306213f, 0.70710676908493042f, OO_SQRT_3 ),
	HALF3(  -0.40824821591377258f, -0.7071068286895752f, OO_SQRT_3 )
};
constant HALF3 bumpBasisTranspose[3] = {
	HALF3( 0.81649661064147949f, -0.40824833512306213f, -0.40824833512306213f ),
	HALF3(  0.0f, 0.70710676908493042f, -0.7071068286895752f ),
	HALF3(  OO_SQRT_3, OO_SQRT_3, OO_SQRT_3 )
};

// _X360 only: REVERSE_DEPTH_ON_X360 left out.

static inline HALF3 CalcReflectionVectorNormalized( HALF3 normal, HALF3 eyeVector )
{
	// compute reflection vector r = 2 * ((n dot v)/(n dot n)) n - v
	return 2.0 * ( dot( normal, eyeVector ) / dot( normal, normal ) ) * normal - eyeVector;
}

static inline HALF3 CalcReflectionVectorUnnormalized( HALF3 normal, HALF3 eyeVector )
{
	// compute reflection vector r = 2 * ((n dot v)/(n dot n)) n - v
	//  multiply all values through by N.N.  uniformly scaling reflection vector won't affect result
	//  since it is used in a cubemap lookup
	return (2.0*(dot( normal, eyeVector ))*normal) - (dot( normal, normal )*eyeVector);
}

static inline float3 HuePreservingColorClamp( float3 c )
{
	// Get the max of all of the color components and a specified maximum amount
	float maximum = max( max( c.x, c.y ), max( c.z, 1.0f ) );

	return (c / maximum);
}

static inline HALF3 HuePreservingColorClamp( HALF3 c, HALF maxVal )
{
	// Get the max of all of the color components and a specified maximum amount
	float maximum = max( max( c.x, c.y ), max( c.z, maxVal ) );
	return (c * ( maxVal / maximum ) );
}

#if (AA_CLAMP==1)
static inline HALF2 ComputeLightmapCoordinates( HALF4 Lightmap1and2Coord, HALF2 Lightmap3Coord )
{
    HALF2 result = saturate(Lightmap1and2Coord.xy) * Lightmap1and2Coord.wz * 0.99;
    result += Lightmap3Coord;
    return result;
}

static inline void ComputeBumpedLightmapCoordinates( HALF4 Lightmap1and2Coord, HALF2 Lightmap3Coord,
									  thread HALF2 &bumpCoord1,
									  thread HALF2 &bumpCoord2,
									  thread HALF2 &bumpCoord3 )
{
    HALF2 result = saturate(Lightmap1and2Coord.xy) * Lightmap1and2Coord.wz * 0.99;
    result += Lightmap3Coord;
    bumpCoord1 = result + HALF2(Lightmap1and2Coord.z, 0);
    bumpCoord2 = result + 2*HALF2(Lightmap1and2Coord.z, 0);
    bumpCoord3 = result + 3*HALF2(Lightmap1and2Coord.z, 0);
}
#else
static inline HALF2 ComputeLightmapCoordinates( HALF4 Lightmap1and2Coord, HALF2 Lightmap3Coord )
{
    return Lightmap1and2Coord.xy;
}

static inline void ComputeBumpedLightmapCoordinates( HALF4 Lightmap1and2Coord, HALF2 Lightmap3Coord,
									  thread HALF2 &bumpCoord1,
									  thread HALF2 &bumpCoord2,
									  thread HALF2 &bumpCoord3 )
{
    bumpCoord1 = Lightmap1and2Coord.xy;
    bumpCoord2 = Lightmap1and2Coord.wz; // reversed order!!!
    bumpCoord3 = Lightmap3Coord.xy;
}
#endif

// Versions of matrix multiply functions which force HLSL compiler to explictly use DOTs,
// not giving it the option of using MAD expansion.
//
// HLSL's mul3x3( float3, float3x3 ) and mul4x3( float4, float4x3 ). A matrix held in registers
// is a "constant float4 *" and uses the versions in source_common.metal; a matrix computed in the
// shader (the skinning blend) is held the same way, as its columns in a float4[3], and uses
// these. Either way mul4x3(v, m) is (dot(v, m[0]), dot(v, m[1]), dot(v, m[2])), and mul3x3 uses
// the .xyz of each column, which is HLSL's ( float3x3 ) cast of a float4x3.
// (_X360 only: the mul() variant left out.)
static inline float3 mul3x3(float3 v, thread const float4 *m)
{
    return float3(dot(v, m[0].xyz), dot(v, m[1].xyz), dot(v, m[2].xyz));
}

static inline float3 mul4x3(float4 v, thread const float4 *m)
{
	return float3(dot(v, m[0]), dot(v, m[1]), dot(v, m[2]));
}

static inline float3 DecompressHDR( float4 input )
{
	return input.rgb * input.a * MAX_HDR_OVERBRIGHT;
}

static inline float4 CompressHDR( float3 input )
{
	// FIXME: want to use min so that we clamp to white, but what happens if we
	// have an albedo component that's less than 1/MAX_HDR_OVERBRIGHT?
	//	float fMax = max( max( color.r, color.g ), color.b );
	float4 output;
	float fMax = min( min( input.r, input.g ), input.b );
	if( fMax > 1.0f )
	{
		float oofMax = 1.0f / fMax;
		output.rgb = oofMax * input.rgb;
		output.a = min( fMax / MAX_HDR_OVERBRIGHT, 1.0f );
	}
	else
	{
		output.rgb = input.rgb;
		output.a = 0.0f;
	}
	return output;
}


static inline float3 LinearToGamma( const float3 f3linear )
{
	return pow( f3linear, 1.0f / 2.2f );
}

static inline float4 LinearToGamma( const float4 f4linear )
{
	return float4( pow( f4linear.xyz, 1.0f / 2.2f ), f4linear.w );
}

static inline float LinearToGamma( const float f1linear )
{
	return pow( f1linear, 1.0f / 2.2f );
}

static inline float3 GammaToLinear( const float3 gamma )
{
	return pow( gamma, 2.2f );
}

static inline float4 GammaToLinear( const float4 gamma )
{
	return float4( pow( gamma.xyz, 2.2f ), gamma.w );
}

static inline float GammaToLinear( const float gamma )
{
	return pow( gamma, 2.2f );
}

// These two functions use the actual sRGB math
static inline float SrgbGammaToLinear( float flSrgbGammaValue )
{
	float x = saturate( flSrgbGammaValue );
	return ( x <= 0.04045f ) ? ( x / 12.92f ) : ( pow( ( x + 0.055f ) / 1.055f, 2.4f ) );
}

static inline float SrgbLinearToGamma( float flLinearValue )
{
	float x = saturate( flLinearValue );
	return ( x <= 0.0031308f ) ? ( x * 12.92f ) : ( 1.055f * pow( x, ( 1.0f / 2.4f ) ) ) - 0.055f;
}

// These twofunctions use the XBox 360's exact piecewise linear algorithm
// (plain math, callable on PC too, so ported)
static inline float X360GammaToLinear( float fl360GammaValue )
{
	float flLinearValue;

	fl360GammaValue = saturate( fl360GammaValue );
	if ( fl360GammaValue < ( 96.0f / 255.0f ) )
	{
		if ( fl360GammaValue < ( 64.0f / 255.0f ) )
		{
			flLinearValue = fl360GammaValue * 255.0f;
		}
		else
		{
			flLinearValue = fl360GammaValue * ( 255.0f * 2.0f ) - 64.0f;
			flLinearValue += floor( flLinearValue * ( 1.0f / 512.0f ) );
		}
	}
	else
	{
		if( fl360GammaValue < ( 192.0f / 255.0f ) )
		{
			flLinearValue = fl360GammaValue * ( 255.0f * 4.0f ) - 256.0f;
			flLinearValue += floor( flLinearValue * ( 1.0f / 256.0f ) );
		}
		else
		{
			flLinearValue = fl360GammaValue * ( 255.0f * 8.0f ) - 1024.0f;
			flLinearValue += floor( flLinearValue * ( 1.0f / 128.0f ) );
		}
	}

	flLinearValue *= 1.0f / 1023.0f;

	flLinearValue = saturate( flLinearValue );
	return flLinearValue;
}

static inline float X360LinearToGamma( float flLinearValue )
{
	float fl360GammaValue;

	flLinearValue = saturate( flLinearValue );
	if ( flLinearValue < ( 128.0f / 1023.0f ) )
	{
		if ( flLinearValue < ( 64.0f / 1023.0f ) )
		{
			fl360GammaValue = flLinearValue * ( 1023.0f * ( 1.0f / 255.0f ) );
		}
		else
		{
			fl360GammaValue = flLinearValue * ( ( 1023.0f / 2.0f ) * ( 1.0f / 255.0f ) ) + ( 32.0f / 255.0f );
		}
	}
	else
	{
		if ( flLinearValue < ( 512.0f / 1023.0f ) )
		{
			fl360GammaValue = flLinearValue * ( ( 1023.0f / 4.0f ) * ( 1.0f / 255.0f ) ) + ( 64.0f / 255.0f );
		}
		else
		{
			fl360GammaValue = flLinearValue * ( ( 1023.0f /8.0f ) * ( 1.0f / 255.0f ) ) + ( 128.0f /255.0f ); // 1.0 -> 1.0034313725490196078431372549016
			if ( fl360GammaValue > 1.0f )
			{
				fl360GammaValue = 1.0f;
			}
		}
	}

	fl360GammaValue = saturate( fl360GammaValue );
	return fl360GammaValue;
}

static inline float SrgbGammaTo360Gamma( float flSrgbGammaValue )
{
	float flLinearValue = SrgbGammaToLinear( flSrgbGammaValue );
	float fl360GammaValue = X360LinearToGamma( flLinearValue );
	return fl360GammaValue;
}

static inline float3 Vec3WorldToTangent( float3 iWorldVector, float3 iWorldNormal, float3 iWorldTangent, float3 iWorldBinormal )
{
	float3 vTangentVector;
	vTangentVector.x = dot( iWorldVector.xyz, iWorldTangent.xyz );
	vTangentVector.y = dot( iWorldVector.xyz, iWorldBinormal.xyz );
	vTangentVector.z = dot( iWorldVector.xyz, iWorldNormal.xyz );
	return vTangentVector.xyz; // Return without normalizing
}

static inline float3 Vec3WorldToTangentNormalized( float3 iWorldVector, float3 iWorldNormal, float3 iWorldTangent, float3 iWorldBinormal )
{
	return normalize( Vec3WorldToTangent( iWorldVector, iWorldNormal, iWorldTangent, iWorldBinormal ) );
}

static inline float3 Vec3TangentToWorld( float3 iTangentVector, float3 iWorldNormal, float3 iWorldTangent, float3 iWorldBinormal )
{
	float3 vWorldVector;
	vWorldVector.xyz = iTangentVector.x * iWorldTangent.xyz;
	vWorldVector.xyz += iTangentVector.y * iWorldBinormal.xyz;
	vWorldVector.xyz += iTangentVector.z * iWorldNormal.xyz;
	return vWorldVector.xyz; // Return without normalizing
}

static inline float3 Vec3TangentToWorldNormalized( float3 iTangentVector, float3 iWorldNormal, float3 iWorldTangent, float3 iWorldBinormal )
{
	return normalize( Vec3TangentToWorld( iTangentVector, iWorldNormal, iWorldTangent, iWorldBinormal ) );
}

#endif //#ifndef COMMON_FXC_H_
