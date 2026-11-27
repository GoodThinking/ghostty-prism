// ============================================================================
// Obsidian Prism Style v2 — Ghostty 1.4+ (macOS Metal) GLSL Shader
// 深空黑曜石「极夜琉纱」呼吸光晕 + 棱镜玻璃切面 + 光谱光标拖尾
//
// 坐标系说明（经 Ghostty 1.4.0 Metal 实测确认）：
//   uv.y = 0.0 为窗口顶部，uv.y = 1.0 为窗口底部。
//
// 调参提示：修改下方常量后，在 Ghostty 内按 Cmd+Shift+, 即时热重载。
// ============================================================================

const float AURA_INTENSITY  = 0.37;  // 底部极光呼吸强度（0.28 偏淡 / 0.37 均衡 / 0.52 偏亮）
const float RIM_INTENSITY   = 0.46;  // 窗口四周棱镜细边与内发光强度
const float TOP_SHEEN       = 0.16;  // 顶部黑曜玻璃冷白镜面反光强度
const float TRAIL_INTENSITY = 0.50;  // 光标移动光谱拖尾强度（0.0 可关闭）
const float CURSOR_GLOW     = 0.24;  // 静止光标冰青微光晕强度（0.0 可关闭）
const float BREATH_SPEED    = 1.08;  // 呼吸节奏速率（约 5.8 秒一次完整呼吸）
const float TRAIL_DURATION  = 0.22;  // 光标拖尾消散时长（秒）

// ---------- 噪声与流场 ----------
float hash21(vec2 p) {
    p = fract(p * vec2(127.1, 311.7));
    p += dot(p, p + 34.53);
    return fract(p.x * p.y);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + vec2(1.0, 0.0));
    float c = hash21(i + vec2(0.0, 1.0));
    float d = hash21(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
    float v = 0.0;
    float a = 0.52;
    mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 4; i++) {
        v += a * vnoise(p);
        p = rot * p * 2.02 + vec2(1.9, 7.3);
        a *= 0.48;
    }
    return v;
}

// Smoked Obsidian 棱镜光谱（深空钴蓝 -> 冰青 -> 虹紫 -> 玫瑰珊瑚 -> 深夜蓝）
vec3 obsidianSpectrum(float phase) {
    float x = fract(phase) * 5.0;
    float f = smoothstep(0.0, 1.0, fract(x));
    vec3 cobalt = vec3(0.240, 0.520, 0.980); // #3D85FA
    vec3 cyan   = vec3(0.320, 0.820, 1.000); // #52D1FF
    vec3 iris   = vec3(0.640, 0.440, 0.920); // #A370EB
    vec3 rose   = vec3(0.950, 0.380, 0.580); // 极夜玫瑰珊瑚
    vec3 deep   = vec3(0.180, 0.340, 0.860); // 深邃电光蓝

    if (x < 1.0) return mix(cobalt, cyan, f);
    if (x < 2.0) return mix(cyan, iris, f);
    if (x < 3.0) return mix(iris, rose, f * 0.82);
    if (x < 4.0) return mix(mix(iris, rose, 0.82), deep, f);
    return mix(deep, cobalt, f);
}

float sdSegment(vec2 p, vec2 a, vec2 b, out float along) {
    vec2 pa = p - a;
    vec2 ba = b - a;
    float denom = max(dot(ba, ba), 1e-5);
    along = clamp(dot(pa, ba) / denom, 0.0, 1.0);
    return length(pa - ba * along);
}

float sdBox(vec2 p, vec2 halfSize) {
    vec2 d = abs(p) - halfSize;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 res = max(iResolution.xy, vec2(1.0));
    vec2 uv = fragCoord / res;
    // 分辨率缩放基准（适配 Retina 2x 屏，确保边线宽度稳定）
    float dp = max(res.y / 900.0, 1.0);

    // Ghostty 1.4 Metal 实测：uv.y = 0 为顶部，uv.y = 1 为底部
    float yFromTop    = uv.y;
    float yFromBottom = 1.0 - uv.y;

    vec4 term = texture(iChannel0, uv);

    // 失焦时保持 0.62 柔和呼吸，聚焦时全亮 1.0
    float focused = (iFocus > 0) ? 1.0 : 0.62;
    float t = iTime * BREATH_SPEED;

    // 聚焦唤醒脉冲（切回窗口 0.9s 内底边极光轻扬）
    float dtFocus = max(0.0, iTime - iTimeFocus);
    float wakePulse = (iFocus > 0)
        ? exp(-dtFocus * 3.0) * smoothstep(0.0, 0.07, dtFocus)
        : 0.0;

    // 双节拍自然呼吸（清晰可见的明暗律动：0.58 <-> 1.12）
    float breathMain = 0.5 + 0.5 * sin(t * 1.12);
    float breathSub  = 0.5 + 0.5 * sin(t * 0.53 + 1.3);
    float breath     = 0.56 + 0.42 * breathMain + 0.14 * breathSub + wakePulse * 0.55;

    // ========================================================================
    // 1. 底部「极夜琉纱」流动呼吸地平线光晕（覆盖底部 ~34% 区域）
    // ========================================================================
    vec2 flowA = vec2(uv.x * 2.4 - t * 0.10, yFromBottom * 3.0 - t * 0.07);
    float mistA = fbm(flowA);
    float mistB = fbm(flowA * 1.55 + vec2(3.7, -t * 0.09) + mistA * 0.6);

    float wave = 0.028 * sin(uv.x * 5.2 - t * 0.72)
               + 0.016 * sin(uv.x * 9.0 + t * 0.46 + mistA * 2.8);
    float reach = 0.26 + 0.05 * breathMain + wakePulse * 0.08;
    float yNorm = max(0.0, (yFromBottom - wave) / reach);

    // 底层紧贴底边的棱镜光脊 + 上浮丝绸极光纱雾（重色彩饱和、低泛白）
    float bottomRidge = exp(-yFromBottom * 24.0) * (0.72 + 0.28 * breathMain);
    float auroraCore  = exp(-yNorm * 3.3) * (0.62 + 0.38 * mistA);
    float auroraVeil  = exp(-yNorm * 1.55) * (0.35 + 0.65 * mistB) * smoothstep(1.32, 0.0, yNorm);

    // 左右下角略微抬升，呈环抱终端底部的弧形极光
    float xArc = 0.72 + 0.28 * sin(uv.x * 3.14159265);
    float specPhase = uv.x * 0.52 - t * 0.075 + mistA * 0.25;
    vec3 auraCol = mix(
        obsidianSpectrum(specPhase),
        obsidianSpectrum(specPhase + 0.30),
        smoothstep(0.20, 0.85, mistB)
    );
    // 降低混白比例（0.10），让底边呈现更纯正的蓝紫极光色而非泛白发亮
    vec3 ridgeCol = mix(auraCol, vec3(0.72, 0.90, 1.0), 0.10);

    vec3 glow = (auraCol * (auroraCore * 0.66 + auroraVeil * 0.42) + ridgeCol * bottomRidge * 0.45)
              * xArc * breath * AURA_INTENSITY * focused;

    // 顶部黑曜玻璃冷青镜面反光
    float topLine = exp(-yFromTop * 38.0);
    float topMist = exp(-yFromTop * 7.5) * (0.45 + 0.35 * breathSub);
    vec3 topCol   = mix(vec3(0.45, 0.74, 1.0), vec3(0.68, 0.54, 0.98), 0.5 + 0.5 * sin(uv.x * 3.2 + t * 0.3));
    glow += topCol * (topLine * 0.55 + topMist * 0.38) * TOP_SHEEN * focused;

    // ========================================================================
    // 2. 窗口四边「黑曜棱镜流光切面」（Retina 自适应清晰边线 + 柔内发光）
    // ========================================================================
    float dLeft   = fragCoord.x / dp;
    float dRight  = (res.x - fragCoord.x) / dp;
    float dTop    = fragCoord.y / dp;
    float dBottom = (res.y - fragCoord.y) / dp;
    float dEdge   = min(min(dLeft, dRight), min(dTop, dBottom));

    // 2.2dp 清晰棱镜流光边 + 24dp 柔和内散射光晕
    float rimLine = exp(-dEdge * 0.52);
    float rimHalo = exp(-dEdge * 0.075) * 0.22;

    vec2 centered = uv - 0.5;
    float angle = atan(centered.y, centered.x) / 6.2831853 + 0.5;
    vec3 rimSpectrum = obsidianSpectrum(angle * 1.25 - t * 0.085);

    // 顶边更清冷镜面，底边更浓郁光谱
    float topFade = smoothstep(0.45, 0.0, yFromTop);
    float botBoost = smoothstep(0.50, 0.0, yFromBottom);
    vec3 rimCol = mix(rimSpectrum, vec3(0.82, 0.92, 1.0), topFade * 0.48);
    float rimBreath = (0.64 + 0.36 * breathMain + wakePulse * 0.48) * (0.65 + 0.20 * botBoost);

    glow += rimCol * (rimLine * 0.90 + rimHalo) * rimBreath * RIM_INTENSITY * focused;

    // ========================================================================
    // 3. 阻尼光谱光标拖尾 + 静止冰青光晕
    // ========================================================================
    if (iFocus > 0 && (TRAIL_INTENSITY > 0.001 || CURSOR_GLOW > 0.001)) {
        // Ghostty Metal：iCurrentCursor.xy 为左上原点像素坐标（若为左下原点自动映射）
        vec2 curSize = max(iCurrentCursor.zw, vec2(2.0, 12.0));
        vec2 prevSize = max(iPreviousCursor.zw, vec2(2.0, 12.0));
        // Ghostty 1.4 Metal 实测：fragCoord.y 向下为 +Y，iCurrentCursor.xy 是 (-X, +Y) 即左下角
        vec2 curCenter  = vec2(iCurrentCursor.x  + curSize.x  * 0.5, iCurrentCursor.y  - curSize.y  * 0.5);
        vec2 prevCenter = vec2(iPreviousCursor.x + prevSize.x * 0.5, iPreviousCursor.y - prevSize.y * 0.5);

        vec3 curTint = length(iCurrentCursorColor.rgb) > 0.05
            ? mix(iCurrentCursorColor.rgb, obsidianSpectrum(t * 0.14), 0.35)
            : vec3(0.361, 0.776, 0.988);

        if (CURSOR_GLOW > 0.001 && iCursorVisible > 0) {
            float dCur = sdBox(fragCoord - curCenter, curSize * 0.5) / dp;
            float halo = exp(-max(dCur, 0.0) * 0.14) * (0.72 + 0.28 * breathMain);
            glow += curTint * halo * CURSOR_GLOW;
        }

        float dtCur = iTime - iTimeCursorChange;
        float moveDist = length(curCenter - prevCenter);
        float maxJump = length(res) * 0.45;
        if (TRAIL_INTENSITY > 0.001 && dtCur >= 0.0 && dtCur < TRAIL_DURATION && moveDist > 1.5 && moveDist < maxJump) {
            float progress = dtCur / TRAIL_DURATION;
            float fade = pow(1.0 - progress, 2.0);
            vec2 tailStart = mix(prevCenter, curCenter, smoothstep(0.0, 1.0, progress * 1.15));

            float along = 0.0;
            float dSeg = sdSegment(fragCoord, tailStart, curCenter, along) / dp;
            float radius = max(curSize.y * 0.28 / dp, 2.5);
            float core = exp(-max(dSeg - radius * 0.35, 0.0) * (0.24 + 0.16 * (1.0 - along)));
            float taper = smoothstep(0.0, 0.25, along);
            vec3 trailCol = mix(obsidianSpectrum(0.30 + along * 0.32 + t * 0.12), curTint, along * 0.72);

            glow += trailCol * core * taper * fade * TRAIL_INTENSITY;
        }
    }

    // ========================================================================
    // 4. 保护文字清晰度与透明毛玻璃的 Screen 柔和叠加
    // ========================================================================
    // 亮前景文字自动减弱叠光，确保代码与中文 100% 锐利不泛糊
    float luma = dot(term.rgb, vec3(0.299, 0.587, 0.114));
    float textProtect = 1.0 - smoothstep(0.30, 0.80, luma) * 0.72;
    glow *= textProtect;

    // 柔光 Screen 合成：暗部显色饱满，亮部绝不死白过曝
    vec3 outRgb = term.rgb + glow * (1.0 - term.rgb * 0.65);
    float glowPeak = max(glow.r, max(glow.g, glow.b));
    float outAlpha = clamp(term.a + glowPeak * 0.85, term.a, 1.0);

    fragColor = vec4(min(outRgb, vec3(outAlpha)), outAlpha);
}
