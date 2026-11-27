#include <metal_stdlib>
using namespace metal;

// A board of cubes, drawn in one instanced call: one instance per pin, plus one more for the base plate.
// Each cube is five faces (the bottom is never seen), built from the vertex id, so there are no vertex buffers.

struct CubeUniforms {
	float4x4 viewProjection;
	float4 board;   // halfW, halfH, pitch, max height
	float4 sizes;   // cube half-width, plate half-width, plate half-height, plate thickness
	uint4 grid;     // nx, ny
	float4 light;   // direction towards the light, strength
	float4 eye;     // camera position, ambient
	float4 plate;   // linear plate colour
	float4 shape;   // rounded cubes: corner radius (0…1 of half-width), top bevel (world), points per corner; w: honeycomb
	float4 rows;    // row pitch, first row's centre from the top edge
};

// A pin's centre: square grid, or a honeycomb with every other row shifted half a pitch.
static float2 pinCentre(uint x, uint y, constant CubeUniforms& U)
{
	float shift = (U.shape.w > 0 && (y & 1u)) ? 0.5 : 0.0;
	return float2(-U.board.x + (float(x) + 0.5 + shift) * U.board.z, U.board.y - U.rows.y - float(y) * U.rows.x);
}

// Unit cube: x and y in -1…1, z in 0…1. Corners go anticlockwise seen from outside.
constant float3 kCorners[20] = {
	float3(-1, -1, 1), float3( 1, -1, 1), float3( 1,  1, 1), float3(-1,  1, 1), // top
	float3( 1, -1, 0), float3( 1,  1, 0), float3( 1,  1, 1), float3( 1, -1, 1), // +x
	float3(-1,  1, 0), float3(-1, -1, 0), float3(-1, -1, 1), float3(-1,  1, 1), // -x
	float3( 1,  1, 0), float3(-1,  1, 0), float3(-1,  1, 1), float3( 1,  1, 1), // +y
	float3(-1, -1, 0), float3( 1, -1, 0), float3( 1, -1, 1), float3(-1, -1, 1), // -y
};
constant float3 kNormals[5] = { float3(0, 0, 1), float3(1, 0, 0), float3(-1, 0, 0), float3(0, 1, 0), float3(0, -1, 0) };
constant uint kTriangle[6] = { 0, 1, 2, 0, 2, 3 };

struct CubeVertex {
	float4 position [[position]];
	float3 world;
	float3 normal [[flat]];
	half3 color [[flat]];
	// 1 on a pin's side faces, which darken towards the plate.
	float sideShade [[flat]];
};

vertex CubeVertex cubeVertex(uint vid [[vertex_id]],
                             uint iid [[instance_id]],
                             constant CubeUniforms& U [[buffer(0)]],
                             texture2d<half, access::read> pins [[texture(0)]])
{
	uint face = vid / 6;
	float3 c = kCorners[face * 4 + kTriangle[vid % 6]];
	float3 n = kNormals[face];

	uint count = U.grid.x * U.grid.y;
	float3 p;
	half3 color;
	float side = 0;
	if (iid < count) {
		uint x = iid % U.grid.x, y = iid / U.grid.x;
		half4 pin = pins.read(uint2(x, y));
		// Never quite flat, so a resting pin's top doesn't fight the plate.
		float h = max(float(pin.a), 0.0) * U.board.w + 0.002;
		float2 centre = pinCentre(x, y, U);
		p = float3(centre + c.xy * U.sizes.x, c.z * h);
		color = pin.rgb;
		side = face == 0 ? 0 : 1;
	} else {
		p = float3(c.xy * U.sizes.yz, (c.z - 1.0) * U.sizes.w);
		color = half3(U.plate.rgb);
	}

	CubeVertex out;
	out.position = U.viewProjection * float4(p, 1);
	out.world = p;
	out.normal = n;
	out.color = color;
	out.sideShade = side;
	return out;
}

static half4 shade(float3 N, float3 world, half3 color, float sideShade, constant CubeUniforms& U);

fragment half4 cubeFragment(CubeVertex in [[stage_in]], constant CubeUniforms& U [[buffer(0)]])
{
	return shade(in.normal, in.world, in.color, in.sideShade, U);
}

// MARK: Rounded cubes
//
// The same pins with a rounded-square footprint and a softened top edge: `n` points around each corner,
// sides and bevel with smooth normals, and a flat top. 60·n vertices per pin. The base plate is the last
// instance, as a plain box from the first 30 vertices (the rest collapse to nothing).

struct RoundVertex {
	float4 position [[position]];
	float3 world;
	float3 normal;
	half3 color [[flat]];
	float sideShade [[flat]];
};

vertex RoundVertex roundVertex(uint vid [[vertex_id]],
                               uint iid [[instance_id]],
                               constant CubeUniforms& U [[buffer(0)]],
                               texture2d<half, access::read> pins [[texture(0)]])
{
	RoundVertex out;
	uint count = U.grid.x * U.grid.y;
	if (iid >= count) {
		if (vid >= 30) {
			out.position = float4(0, 0, 2, 1); // behind the far plane, and zero area
			out.world = float3(0); out.normal = float3(0, 0, 1); out.color = half3(0); out.sideShade = 0;
			return out;
		}
		uint face = vid / 6;
		float3 c = kCorners[face * 4 + kTriangle[vid % 6]];
		float3 p = float3(c.xy * U.sizes.yz, (c.z - 1.0) * U.sizes.w);
		out.position = U.viewProjection * float4(p, 1);
		out.world = p;
		out.normal = kNormals[face];
		out.color = half3(U.plate.rgb);
		out.sideShade = 0;
		return out;
	}

	uint x = iid % U.grid.x, y = iid / U.grid.x;
	half4 pin = pins.read(uint2(x, y));
	float h = max(float(pin.a), 0.0) * U.board.w + 0.002;
	float2 centre = pinCentre(x, y, U);
	float hw = U.sizes.x;

	uint n = max(uint(U.shape.z), 2u);
	uint P = 4 * n;
	float rc = clamp(U.shape.x, 0.0, 1.0);          // corner radius, fraction of half-width
	float bevel = min(U.shape.y, h * 0.5);           // how far the top edge rounds over

	// Which part this vertex belongs to: sides (6P), bevel (6P), top fan (3P).
	uint part, j, k;
	if (vid < 6 * P) { part = 0; j = vid / 6; k = vid % 6; }
	else if (vid < 12 * P) { part = 1; j = (vid - 6 * P) / 6; k = (vid - 6 * P) % 6; }
	else { part = 2; j = (vid - 12 * P) / 3; k = (vid - 12 * P) % 3; }

	// Quads are (j, lower) (j+1, lower) (j+1, upper) (j, upper); the fan is (centre, j, j+1).
	uint corner = 0;
	bool upper = false;
	bool atCentre = false;
	if (part < 2) {
		uint q = kTriangle[k];
		corner = (q == 1 || q == 2) ? (j + 1) % P : j;
		upper = q >= 2;
	} else {
		atCentre = k == 0;
		corner = k == 2 ? (j + 1) % P : j;
	}

	uint quadrant = corner / n;
	float t = float(corner % n) / float(n - 1);
	float angle = (float(quadrant) + t) * M_PI_2_F;
	float2 dir = float2(cos(angle), sin(angle));
	float2 sgn = float2(quadrant == 0 || quadrant == 3 ? 1.0 : -1.0, quadrant < 2 ? 1.0 : -1.0);
	float2 rim = (sgn * (1.0 - rc) + dir * rc) * hw;   // footprint edge, world units from the centre

	float3 p, N;
	if (part == 0) {
		p = float3(rim, upper ? h - bevel : 0.0);
		N = float3(dir, 0);
	} else if (part == 1) {
		p = upper ? float3(rim - dir * bevel, h) : float3(rim, h - bevel);
		N = upper ? float3(0, 0, 1) : float3(dir, 0);
	} else {
		p = atCentre ? float3(0, 0, h) : float3(rim - dir * bevel, h);
		N = float3(0, 0, 1);
	}
	p.xy += centre;

	out.position = U.viewProjection * float4(p, 1);
	out.world = p;
	out.normal = N;
	out.color = pin.rgb;
	out.sideShade = 1;
	return out;
}

fragment half4 roundFragment(RoundVertex in [[stage_in]], constant CubeUniforms& U [[buffer(0)]])
{
	// Tops are flat; only the sides and the rounded edge need their normal renormalised.
	float3 N = normalize(in.normal);
	float side = in.sideShade * (1.0 - step(0.999, N.z));
	return shade(N, in.world, in.color, side, U);
}

// MARK: Hexagonal columns
//
// Pointy-topped hexagonal prisms on a honeycomb: six side quads (36 vertices) and a top fan (18). Flat to flat
// they're as wide as a cube, so neighbours meet exactly at full fill. The plate is the last instance, a box from
// the first 30 vertices.

vertex CubeVertex hexVertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            constant CubeUniforms& U [[buffer(0)]],
                            texture2d<half, access::read> pins [[texture(0)]])
{
	CubeVertex out;
	uint count = U.grid.x * U.grid.y;
	if (iid >= count) {
		if (vid >= 30) {
			out.position = float4(0, 0, 2, 1);
			out.world = float3(0); out.normal = float3(0, 0, 1); out.color = half3(0); out.sideShade = 0;
			return out;
		}
		uint face = vid / 6;
		float3 c = kCorners[face * 4 + kTriangle[vid % 6]];
		float3 p = float3(c.xy * U.sizes.yz, (c.z - 1.0) * U.sizes.w);
		out.position = U.viewProjection * float4(p, 1);
		out.world = p;
		out.normal = kNormals[face];
		out.color = half3(U.plate.rgb);
		out.sideShade = 0;
		return out;
	}

	uint x = iid % U.grid.x, y = iid / U.grid.x;
	half4 pin = pins.read(uint2(x, y));
	float h = max(float(pin.a), 0.0) * U.board.w + 0.002;
	float2 centre = pinCentre(x, y, U);
	// Circumradius from the half-width (flat to flat).
	float R = U.sizes.x * 1.1547005;

	float3 p, N;
	float side;
	if (vid < 36) {
		// Side j runs between corners j and j+1; corners sit at 30° + 60°·j, so tips point up and down.
		uint j = vid / 6, q = kTriangle[vid % 6];
		uint corner = (q == 1 || q == 2) ? (j + 1) % 6 : j;
		float a = M_PI_F / 6.0 + float(corner) * M_PI_F / 3.0;
		p = float3(centre + float2(cos(a), sin(a)) * R, q >= 2 ? h : 0.0);
		float mid = float(j) * M_PI_F / 3.0 + M_PI_F / 3.0;
		N = float3(cos(mid), sin(mid), 0);
		side = 1;
	} else {
		uint j = (vid - 36) / 3, k = (vid - 36) % 3;
		if (k == 0) {
			p = float3(centre, h);
		} else {
			uint corner = k == 1 ? j : (j + 1) % 6;
			float a = M_PI_F / 6.0 + float(corner) * M_PI_F / 3.0;
			p = float3(centre + float2(cos(a), sin(a)) * R, h);
		}
		N = float3(0, 0, 1);
		side = 0;
	}

	out.position = U.viewProjection * float4(p, 1);
	out.world = p;
	out.normal = N;
	out.color = pin.rgb;
	out.sideShade = side;
	return out;
}

static half4 shade(float3 N, float3 world, half3 color, float sideShade, constant CubeUniforms& U)
{
	float3 L = U.light.xyz;
	float diffuse = max(dot(N, L), 0.0) * U.light.w;
	// A little more light from above than from the sides.
	float ambient = U.eye.w * (0.7 + 0.3 * N.z);
	// Fake contact shading: the foot of each cube is darker, which separates neighbours cheaply.
	float foot = mix(1.0, mix(0.45, 1.0, smoothstep(0.0, U.board.z * 0.9, world.z)), sideShade);

	float3 V = normalize(U.eye.xyz - world);
	float3 H = normalize(L + V);
	float spec = pow(max(dot(N, H), 0.0), 40.0) * 0.12 * U.light.w;

	float3 albedo = float3(color);
	float3 rgb = albedo * (ambient + diffuse) * foot + spec * foot;
	return half4(half3(rgb), 1);
}
