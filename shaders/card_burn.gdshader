shader_type canvas_item;

// 卡牌烧毁/溶解（借鉴参考项目 dissolve2d.gdshader：噪声阈值 + 燃烧边缘色）。
// 预览卡手牌溢出 / 疲劳抽卡时用；dissolve_value 1 → 0 烧掉整张卡面。
uniform sampler2D dissolve_texture : source_color;
uniform float dissolve_value : hint_range(0.0, 1.0) = 1.0;
uniform float burn_border_size : hint_range(0.0, 1.0, 0.01) = 0.08;
uniform vec4 burn_color : source_color = vec4(1.0, 0.42, 0.08, 1.0);

void fragment() {
	vec4 main_texture = texture(TEXTURE, UV);
	vec4 noise_texture = texture(dissolve_texture, UV);
	float burn_size_step = burn_border_size * step(0.001, dissolve_value) * step(dissolve_value, 0.999);
	float threshold = smoothstep(noise_texture.x - burn_size_step, noise_texture.x, dissolve_value);
	float border = smoothstep(noise_texture.x, noise_texture.x + burn_size_step, dissolve_value);
	COLOR.a = main_texture.a * threshold;
	COLOR.rgb = mix(burn_color.rgb, main_texture.rgb, border);
}
