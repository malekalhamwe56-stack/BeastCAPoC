#version 300 es
// Adaptive sharpening followed by colour correction.
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform sampler2D uTex;
uniform vec2 uTexel;
uniform float uSharp, uBright, uContrast, uSat, uWarm, uGamma;
out vec4 o;
void main() {
    vec3 c = texture(uTex, vUv).rgb;
    vec3 n = texture(uTex, vUv + vec2(0.0, uTexel.y)).rgb;
    vec3 s = texture(uTex, vUv - vec2(0.0, uTexel.y)).rgb;
    vec3 e = texture(uTex, vUv + vec2(uTexel.x, 0.0)).rgb;
    vec3 w = texture(uTex, vUv - vec2(uTexel.x, 0.0)).rgb;
    vec3 mn = min(c, min(min(n, s), min(e, w)));
    vec3 mx = max(c, max(max(n, s), max(e, w)));
    vec3 amp = sqrt(clamp(min(mn, 1.0 - mx) / max(mx, vec3(0.0001)), 0.0, 1.0));
    vec3 k = -amp * (0.2 * uSharp);
    c = clamp((c + (n + s + e + w) * k) / (1.0 + 4.0 * k), 0.0, 1.0);

    c = pow(c, vec3(1.0 / uGamma));
    c = (c - 0.5) * uContrast + 0.5 + uBright;
    c = mix(vec3(dot(c, vec3(0.2126, 0.7152, 0.0722))), c, uSat);
    c *= vec3(1.0 + 0.12 * uWarm, 1.0, 1.0 - 0.12 * uWarm);
    o = vec4(clamp(c, 0.0, 1.0), 1.0);
}
