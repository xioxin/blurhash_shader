// Optimized BlurHash reconstruction shader.
//
// Compared to the reference implementation in `blurhash_64_naive.frag`, the
// inner loop no longer calls `cos` (or performs a division / two `floor`s) for
// every decoded coefficient. Instead it walks the cosine basis with the
// Chebyshev recurrence along both axes:
//
//     cos((k + 1) * a) = 2 * cos(a) * cos(k * a) - cos((k - 1) * a)
//
// Only `cos(theta.x)` and `cos(theta.y)` are evaluated per fragment, and the
// per-axis progression costs two multiplies and one subtraction. The column
// pointer is reset (and the row pointer advanced) whenever a row of the
// coefficient grid wraps, which keeps the traversal in the same row-major order
// as the reference shader so the output is directly comparable.
//
// Error analysis: the recurrence is evaluated for at most 9 grid cells per axis
// (BlurHash grids are at most 9x9, and this package caps the coefficient count
// at 64), with an amplification factor of |2 * cos(a)| <= 2. In float32 that
// keeps the reconstruction error around 1e-6..1e-5 in linear light, i.e. well
// below a single 8-bit step after the sRGB transfer function.
//
// The loop bound stays a compile time constant (64) with an early `break` so
// the shader keeps compiling to the same constant-index form on GLES-based
// backends, and `colors` is only indexed by the loop counter.
//
// The uniform layout MUST stay in sync with `blurhash_64_naive.frag` and with
// `BlurData.paint` in `lib/src/blur_hash.dart`:
//   startPos        -> floats 0,1
//   iResolution     -> floats 2,3
//   num             -> floats 4,5
//   colors[64]      -> floats 6 .. 6 + 64*4 - 1 (vec4 per coefficient)
#version 460 core
#include <flutter/runtime_effect.glsl>
#define PI 3.14159265358979323846
#define MAX_COLOR_COUNT 64

out vec4 fragColor;
uniform vec2 startPos;
uniform vec2 iResolution;
uniform vec2 num;
uniform vec4 colors[MAX_COLOR_COUNT];

float linearTosRGB(float value) {
    float v = clamp(value, 0.0, 1.0);
    return (v <= 0.0031308) ? (v * 12.92) : (1.055 * pow(v, 1.0 / 2.4) - 0.055);
}

void main() {
    vec2 uv = (FlutterFragCoord().xy - startPos.xy) / iResolution.xy;
    vec2 theta = uv * PI;

    int numX = int(num.x);
    int count = numX * int(num.y);
    if (count > MAX_COLOR_COUNT) {
        count = MAX_COLOR_COUNT;
    }

    // cos(a) drives the recurrence for each axis.
    float cosX = cos(theta.x);
    float cosY = cos(theta.y);
    float twoCosX = 2.0 * cosX;
    float twoCosY = 2.0 * cosY;

    // Column pointer: cx = cos(col * theta.x), cxPrev = cos((col - 1) * theta.x).
    // Row pointer:    cy = cos(row * theta.y), cyPrev = cos((row - 1) * theta.y).
    // At (col, row) == (0, 0) both pointers evaluate to cos(0) == 1.
    float cxPrev = cosX;
    float cx = 1.0;
    float cyPrev = cosY;
    float cy = 1.0;
    int col = 0;
    vec3 color = vec3(0.0);

    for (int index = 0; index < MAX_COLOR_COUNT; index++) {
        if (index >= count) break;
        color += colors[index].rgb * (cx * cy);

        // Advance the column pointer.
        float cxNext = twoCosX * cx - cxPrev;
        cxPrev = cx;
        cx = cxNext;

        col += 1;
        if (col >= numX) {
            // Next row: reset the column pointer, advance the row pointer.
            col = 0;
            cxPrev = cosX;
            cx = 1.0;

            float cyNext = twoCosY * cy - cyPrev;
            cyPrev = cy;
            cy = cyNext;
        }
    }

    fragColor = vec4(
    linearTosRGB(color.r),
    linearTosRGB(color.g),
    linearTosRGB(color.b),
    1.0);
}
