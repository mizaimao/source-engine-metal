// Port of spritecard_vsxx.fxc for the vs20 label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/spritecard_vsxx.fxc.
//  STATIC: "ZOOM_ANIMATE_SEQ2"		"0..1" [vs20]
//  STATIC: "DUALSEQUENCE"			"0..1" [vs20]
//	STATIC: "EXTRACTGREENALPHA"		"0..1" [vs20]

//  STATIC: "ZOOM_ANIMATE_SEQ2"		"0..0" [vs11]
//  STATIC: "DUALSEQUENCE"			"0..0" [vs11]
//	STATIC: "EXTRACTGREENALPHA"		"0..0" [vs11]

//	STATIC: "USE_INSTANCING"		"0..1" [vs20]
//	DYNAMIC: "ORIENTATION"			"0..2"


// Valve's build passes /DSHADER_MODEL_VS_2_0=1 for a vs20 program; kept as the other files have it.
#ifndef SHADER_MODEL_VS_2_0
#define SHADER_MODEL_VS_2_0 1
#endif
#include "common_vs_fxc.metal"

#define cModelView				(c.vc + SHADER_SPECIFIC_CONST_0)	// float4x3, c48 to c50
#define cProj					(c.vc + SHADER_SPECIFIC_CONST_3)	// float4x4, c51 to c54

#if ZOOM_ANIMATE_SEQ2
#define ScaleParms				(c.vc[SHADER_SPECIFIC_CONST_7])
#define OLDFRM_SCALE_START (ScaleParms.x)
#define OLDFRM_SCALE_END (ScaleParms.y)
#endif

#define SizeParms				(c.vc[SHADER_SPECIFIC_CONST_8])
#define SizeParms2				(c.vc[SHADER_SPECIFIC_CONST_9])
#define ViewportTransformScaled	(c.vc[SHADER_SPECIFIC_CONST_10])

#define MINIMUM_SIZE_FACTOR (SizeParms.x)
#define MAXIMUM_SIZE_FACTOR (SizeParms.y)

#define START_FADE_SIZE_FACTOR (SizeParms.z)
#define END_FADE_SIZE_FACTOR (SizeParms.w)

// alpha fade w/ distance
#define START_FAR_FADE  ( SizeParms2.x )
#define FAR_FADE_FACTOR ( SizeParms2.y )	   // alpha = 1-min(1,max(0, (dist-start_fade)*factor))

// _X360 only: the instancing defines (CONST_PC, VERTEX_INDEX_PARAM_360, DO_INSTANCING) left out.
// USE_INSTANCING changes nothing on PC.


// The HLSL's VS_INPUT, filled from SourceVertex at the top of vertexMain.
struct VS_INPUT
{
	// This is all of the stuff that we ever use.
	float4 vTint;				// COLOR
	float4 vPos;				// POSITION
	float4 vTexCoord0;			// TEXCOORD0
	float4 vTexCoord1;			// TEXCOORD1
	float4 vParms;				// TEXCOORD2   // frame blend, rot, radius, yaw
	// FIXME: remove this vertex element for (USE_INSTANCING == 1), need to shuffle the following elements down
	float2 vCornerID;			// TEXCOORD3   // 0,0 1,0 1,1 0,1
	float4 vTexCoord2;			// TEXCOORD4
#if DUALSEQUENCE
	float4 vSeq2TexCoord0;		// TEXCOORD5
	float4 vSeq2TexCoord1;		// TEXCOORD6
	float4 vParms1;				// TEXCOORD7  // second frame blend, ?,?,?
#endif
};

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct VS_OUTPUT
{
    float4 projPos			[[position]];

	float4 texCoord0		[[user(TEXCOORD0)]];	// float2
	float4 texCoord1		[[user(TEXCOORD1)]];	// float2
	float4 argbcolor		[[user(COLOR0)]];		// HLSL semantic COLOR
	float4 blendfactor0		[[user(TEXCOORD2)]];
	float4 texCoord2		[[user(TEXCOORD3)]];	// float2
#if !defined( SHADER_MODEL_VS_1_1 )
	float4 blendfactor1		[[user(TEXCOORD4)]];	// for extracting green/alpha
#endif
#if DUALSEQUENCE
	float4 vSeq2TexCoord0   [[user(TEXCOORD5)]];	// float2
	float4 vSeq2TexCoord1   [[user(TEXCOORD6)]];	// float2
#endif

	// _X360 only: vScreenPos_ReverseZ left out.
	float4 vScreenPos		[[user(TEXCOORD7)]];
};

#define BLENDFACTOR v.vParms.x
#define ROTATION v.vParms.y
#define RADIUS v.vParms.z
#define YAW (v.vParms.w)

#if ( ZOOM_ANIMATE_SEQ2 )
static float getlerpscaled( float l_in, float s0, float s1, float ts )
{
	l_in = 2.0*(l_in-.5);
	l_in *= lerp(s0,s1,ts);
	return 0.5+0.5*l_in;
}

static float getlerpscale_for_old_frame( float l_in, float ts, constant SourceConstants &c )
{
	return getlerpscaled( l_in, OLDFRM_SCALE_START, OLDFRM_SCALE_END, ts);
}

static float getlerpscale_for_new_frame( float l_in, float ts, constant SourceConstants &c )
{
	return getlerpscaled( l_in, 1.0, OLDFRM_SCALE_START, ts );
}
#endif // ZOOM_ANIMATE_SEQ2

// _X360 only: InstancedVertexRead (DO_INSTANCING) left out.

static VS_OUTPUT vertexMain( SourceVertex sourceVertex, constant SourceConstants &c )
{
	VS_INPUT v;
	v.vTint				= sourceVertex.color;
	v.vPos				= sourceVertex.position;
	v.vTexCoord0		= sourceVertex.texcoord[0];
	v.vTexCoord1		= sourceVertex.texcoord[1];
	v.vParms			= sourceVertex.texcoord[2];
	v.vCornerID			= sourceVertex.texcoord[3].xy;
	v.vTexCoord2		= sourceVertex.texcoord[4];
#if DUALSEQUENCE
	v.vSeq2TexCoord0	= sourceVertex.texcoord[5];
	v.vSeq2TexCoord1	= sourceVertex.texcoord[6];
	v.vParms1			= sourceVertex.texcoord[7];
#endif

	// HLSL: "VS_OUTPUT o;", not zeroed, but every field is written below.
	VS_OUTPUT o = {};

	// _X360 only: "if ( USE_INSTANCING ) InstancedVertexRead( v, Index );" left out.

#if SHADER_MODEL_VS_1_1
	float4 tint = v.vTint;
#else
	float4 tint = GammaToLinear( v.vTint );
#endif

	// HLSL: sincos( YAW, sc_yaw.y, sc_yaw.x );
	float2 sc_yaw;
	sc_yaw.y = sin( YAW );
	sc_yaw.x = cos( YAW );

	// HLSL: sincos( ROTATION, sc.y, sc.x );
	float2 sc;
	sc.y = sin( ROTATION );
	sc.x = cos( ROTATION );

	float2 ix=2*v.vCornerID.xy-1;
	float x1=dot(ix,sc);
	float y1=sc.x*ix.y-sc.y*ix.x;

	float4 projPos;
	float3 worldPos;
	worldPos = mul4x3( v.vPos, cModel[0] );

	float rad = RADIUS;
	float3 v2p = ( worldPos - cEyePos );
	float l = length(v2p);
	rad=max(rad, MINIMUM_SIZE_FACTOR * l);
	// now, perform fade out
#ifndef SHADER_MODEL_VS_1_1
	if ( rad > START_FADE_SIZE_FACTOR * l )
	{
		if ( rad > END_FADE_SIZE_FACTOR *l )
		{
			tint = float4( 0 );
			rad = 0;											// cull so we emit 0-sized sprite
		}
		else
		{
			tint *= 1-(rad-START_FADE_SIZE_FACTOR*l)/(END_FADE_SIZE_FACTOR*l-START_FADE_SIZE_FACTOR*l);
		}
	}
#endif


#ifndef SHADER_MODEL_VS_1_1
	// perform far fade
	// HLSL: "1-min(1, max(0, ...))"; float literals here, for MSL's overloads.
	float tscale =  1-min(1.0f, max(0.0f, (l-START_FAR_FADE)*FAR_FADE_FACTOR) );
	tint *= tscale;

	if ( tscale <= 0)
		rad = 0;											// cull so we emit 0-sized sprite
#endif

	rad=min(rad, MAXIMUM_SIZE_FACTOR * l);

#if ORIENTATION == 0
	// Screen-aligned case
	float3 viewPos;
	viewPos = mul4x3( v.vPos, cModelView );

	float3 disp=float3( -x1,y1,0);
 	float tmpx=disp.x*sc_yaw.x+disp.z*sc_yaw.y;
 	disp.z = disp.z*sc_yaw.x-disp.x*sc_yaw.y;
 	disp.x=tmpx;

	viewPos.xyz += disp * rad;

	projPos  = mul4x4( float4(viewPos, 1.0f), cProj );
#endif

#if ORIENTATION == 1
	// Z-aligned case
	if (l > rad/2)
	{
		float3 up = float3(0,0,1);
		float3 right = normalize(cross(up, v2p));
		float tmpx=right.x*sc_yaw.x+right.y*sc_yaw.y;
		right.y = right.y*sc_yaw.x-right.x*sc_yaw.y;
		right.x=tmpx;

		worldPos += (x1*rad)*right;
		worldPos.z += (y1*rad)*up.z;

#ifndef SHADER_MODEL_VS_1_1
		if (l < rad*2 )
		{
			tint *= hlsl_smoothstep(rad/2,rad,l);
		}
#endif

	}
	projPos  = mul4x4( float4(worldPos, 1.0f), cViewProj );
#endif

#if ORIENTATION == 2
	// aligned with z plane case - easy
	// HLSL: "v.vPos+RADIUS*float3( y1,x1,0)" into a float3, which takes v.vPos.xyz.
	float3 wpos=v.vPos.xyz+RADIUS*float3( y1,x1,0);
	projPos  = mul4x4( float4(wpos, 1.0f), cModelViewProj );
#endif

	o.blendfactor0 = float4( v.vParms.x, 0, 0, 0 );
	o.projPos		= projPos;
	o.texCoord0.x	= lerp( v.vTexCoord0.z, v.vTexCoord0.x, v.vCornerID.x );
	o.texCoord0.y	= lerp( v.vTexCoord0.w, v.vTexCoord0.y, v.vCornerID.y );
	o.texCoord1.x	= lerp( v.vTexCoord1.z, v.vTexCoord1.x, v.vCornerID.x );
	o.texCoord1.y	= lerp( v.vTexCoord1.w, v.vTexCoord1.y, v.vCornerID.y );
	o.texCoord2.x	= lerp( v.vTexCoord2.z, v.vTexCoord2.x, v.vCornerID.x );
	o.texCoord2.y	= lerp( v.vTexCoord2.w, v.vTexCoord2.y, v.vCornerID.y );

#if ( DUALSEQUENCE )
	float2 lerpold = v.vCornerID.xy;
	float2 lerpnew = v.vCornerID.xy;

#if ( ZOOM_ANIMATE_SEQ2 )
		lerpold.x = getlerpscale_for_old_frame( v.vCornerID.x, v.vParms1.x, c );
		lerpold.y = getlerpscale_for_old_frame( v.vCornerID.y, v.vParms1.x, c );
		lerpnew.x = getlerpscale_for_new_frame( v.vCornerID.x, v.vParms1.x, c );
		lerpnew.y = getlerpscale_for_new_frame( v.vCornerID.y, v.vParms1.x, c );
#endif

	o.vSeq2TexCoord0.xy	= lerp( v.vSeq2TexCoord0.zw, v.vSeq2TexCoord0.xy, lerpold.xy );
	o.vSeq2TexCoord1.xy	= lerp( v.vSeq2TexCoord1.zw, v.vSeq2TexCoord1.xy, lerpnew.xy );

	o.blendfactor0.z = v.vParms1.x;
#endif


#if !defined( SHADER_MODEL_VS_1_1 )

	o.blendfactor1 = float4( 0.0f, 0.0f, 0.0f, 0.0f );

#if ( EXTRACTGREENALPHA )
														// Input range	  Output range
		if ( v.vParms.x < 0.25f )						// 0.0 .. 0.25
		{
			o.blendfactor0.a = v.vParms.x * 2 + 0.5f;					// 0.5 .. 1.0
			o.blendfactor0.g = 1 - o.blendfactor0.a;					// 0.5 .. 0.0
		}
		else if ( v.vParms.x < 0.75f )					// 0.25 .. 0.75
		{
			o.blendfactor1.g = v.vParms.x * 2 - 0.5f;					// 0.0 .. 1.0
			o.blendfactor0.a = 1 - o.blendfactor1.g;					// 1.0 .. 0.0
		}
		else											// 0.75 .. 1.0
		{
			o.blendfactor1.a = v.vParms.x * 2 - 1.5f;					// 0.0 .. 0.5
			o.blendfactor1.g = 1 - o.blendfactor1.a;					// 1.0 .. 0.5
		}
#endif

#endif

	// Map projected position to the refraction texture
	float2 vScreenPos;
	vScreenPos.x = projPos.x;
	vScreenPos.y = -projPos.y; // invert Y
	vScreenPos = (vScreenPos + projPos.w) * 0.5f;

	// Need to also account for the viewport transform, which matters when rendering with mat_viewportscale != 1.0
	vScreenPos = (vScreenPos * ViewportTransformScaled.xy) + (projPos.w * ViewportTransformScaled.zw);

	// _X360 only: o.vScreenPos_ReverseZ left out.
	o.vScreenPos = float4(vScreenPos.x, vScreenPos.y, projPos.z, projPos.w );

	o.argbcolor = tint;

	// COLOR0 reaches the pixel shader through OpenGL's clamped vertex colors (PORTING.md rule 7).
	o.argbcolor = saturate( o.argbcolor );

	return o;
}
