shader_type canvas_item;
render_mode blend_premul_alpha;

// 标准型辉光（2026-12-23 实装）：圆 / 圆角矩形 / 菱形 的「硬边 + 渐隐光晕 + 扩散环 + 呼吸」。
//
// 为什么不采样贴图 alpha（那是 aura.gdshader 的路子）：这三个都是标准几何形状，
// 解析 SDF 精确、无锯齿、成本恒定；而且不依赖素材的透明留白 —— 节点矩形由
// ShapeGlow.fit_around() 按「形状 + 光晕余量」自己算，光晕不会被节点 quad 边缘裁掉。
// 不规则剪影（角色贴图）仍归 aura.gdshader，不在本 shader 职责内。
//
// 坐标系：形状永远居中于本节点矩形。p = (UV - 0.5) * quad_size → 节点局部像素，原点在形状中心。
// d = 有符号距离：< 0 在形状内（不画），0 = 形状边界，> 0 向外。
//
// 由内到外三层（都只画在形状外侧，发光层垫在卡面 / 图标下面）：
//   1) 硬边   d ∈ [0, edge_width]，alpha = 1 —— 贴着形状的清晰亮边，状态一眼可读（不参与呼吸）
//   2) 光晕   d 从 edge_width 走到 edge_width + halo_width，alpha 按 (1 - t)^2 渐隐到 0
//   3) 扩散环 一条随时间从硬边外沿向外走、边走边淡的窄环（参考「呼吸灯光圈」的外扩环）
// 呼吸：光晕亮度随 TIME 在 [1 - pulse_depth, 1] 之间脉动；pulse_phase 用来错开同屏多个实例。
//
// 颜色走 GlowPalette（绿=可操作 / 黄=选中或操作中 / 红=目标 / 蓝=费用联动）。
//
// ⚠️ 与 aura.gdshader 相同的坑：片段里覆写 COLOR，modulate / self_modulate 会被吃掉，
// 颜色只认 glow_color uniform；输出按预乘 alpha 写（rgb * a, a），配合 blend_premul_alpha。

uniform int shape_kind = 0; // 0 = 圆, 1 = 圆角矩形, 2 = 菱形
uniform vec2 quad_size = vec2(64.0);
// 形状半尺寸（局部像素）：圆 = (半径, 半径)；圆角矩形 / 菱形 = (半宽, 半高)
uniform vec2 shape_half = vec2(31.0);
uniform float corner_radius = 4.0; // 仅圆角矩形用
uniform vec4 glow_color : source_color = vec4(1.0);

uniform float edge_width = 2.0;
uniform float halo_width = 6.0;
uniform float halo_strength = 0.55;
uniform float ring_strength = 0.5;
uniform float ring_half_width = 1.5;
uniform float pulse_speed = 0.7;  // 呼吸 / 扩散环速度（次/秒）
uniform float pulse_depth = 0.35; // 光晕亮度脉动幅度（0 = 不呼吸）
uniform float pulse_phase = 0.0;  // 0..1，错开相位

float sd_shape(vec2 p) {
	if (shape_kind == 0) {
		return length(p) - shape_half.x;
	}
	if (shape_kind == 1) {
		// 圆角矩形（Inigo Quilez 的 sdRoundBox）：b = 内缩圆角后的半尺寸
		vec2 b = max(shape_half - vec2(corner_radius), vec2(0.0));
		vec2 q = abs(p) - b;
		return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - corner_radius;
	}
	// 菱形：第一象限的边是 x/a + y/b = 1 → 距离 = (b|x| + a|y| - ab) / sqrt(a² + b²)。
	// 顶点外侧略有偏差，但描边 / 光晕只关心边界附近，够用。
	vec2 ab = shape_half;
	return (ab.y * abs(p.x) + ab.x * abs(p.y) - ab.x * ab.y) / sqrt(ab.x * ab.x + ab.y * ab.y);
}

void fragment() {
	vec2 p = (UV - 0.5) * quad_size;
	float d = sd_shape(p);
	if (d <= 0.0) {
		discard; // 形状内部不画：发光层永远垫在卡面 / 图标 / 水晶下面
	}
	// 固定 0.75px 抗锯齿：SDF 的梯度模长恒为 1（距离就是像素），不需要 fwidth ——
	// 也避免了 gl_compatibility / 不同驱动上对屏幕导数函数的支持差异。
	float aa = 0.75;

	// 1) 硬边
	float edge = 1.0 - smoothstep(edge_width - aa, edge_width + aa, d);

	// 2) 光晕（空间上的渐隐）
	float t = clamp((d - edge_width) / max(halo_width, 0.0001), 0.0, 1.0);
	float breathe = 1.0 - pulse_depth * (0.5 - 0.5 * cos(TAU * (TIME * pulse_speed + pulse_phase)));
	float halo = (1.0 - t) * (1.0 - t) * halo_strength * breathe;

	// 3) 扩散环：相位 0 从硬边外沿出发，相位 1 走到光晕尽头并消散
	float ph = fract(TIME * pulse_speed + pulse_phase);
	float ring_d = edge_width + ph * halo_width;
	float ring = (1.0 - ph) * (1.0 - ph) * ring_strength
			* (1.0 - smoothstep(0.0, max(ring_half_width, 0.0001), abs(d - ring_d)));

	float a = clamp(max(edge, max(halo, ring)), 0.0, 1.0);
	COLOR = vec4(glow_color.rgb * a, a); // 预乘 alpha，配合 blend_premul_alpha
}
