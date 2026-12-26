#version 450
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;
    vec4 cornerRadii;
    vec4 fillColor;
    vec4 outlineColor;
    float outlineWidth;
} ubuf;

void main() {
    // Analytical rounded rectangle rather than a tessellated polygon. The
    // coverage is measured in physical pixels, including fractional scaling.
    vec2 halfSize = ubuf.itemSize * 0.5;
    vec2 p = (qt_TexCoord0 - 0.5) * (ubuf.itemSize + vec2(4.0));
    float radius = p.y < 0.0
        ? (p.x < 0.0 ? ubuf.cornerRadii.x : ubuf.cornerRadii.y)
        : (p.x < 0.0 ? ubuf.cornerRadii.w : ubuf.cornerRadii.z);
    radius = clamp(radius, 0.0, min(halfSize.x, halfSize.y));
    vec2 q = abs(p) - halfSize + vec2(radius);
    float distance = min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - radius;
    // Slightly wider coverage on corners eliminates the hard stair step
    // without spreading a soft halo over straight borders.
    float pixel = max(fwidth(distance), 0.001);
    float corner = step(0.0,min(q.x,q.y));
    float edge = pixel * mix(1.0, 1.75, corner);
    float coverage = smoothstep(-0.5 * edge, 0.5 * edge, -distance);
    float inner = smoothstep(-0.5 * edge, 0.5 * edge, -distance - max(0.0, ubuf.outlineWidth));
    vec4 borderOverFill = ubuf.outlineColor + ubuf.fillColor * (1.0 - ubuf.outlineColor.a);
    vec4 result = ubuf.fillColor * inner + borderOverFill * max(0.0, coverage - inner);
    fragColor = result * ubuf.qt_Opacity;
}
