shader_type canvas_item;

// 卡面“假 3D”透视（借鉴 Godot4-Fake3D-Card-Game-UI-Demo 的 fake3d.gdshader，MIT；
// 去掉绿幕删除）。**用于卡牌飞入/飞出时的翻转（卡背 ↔ 卡面）与轻微扭转**，悬停不再使用。
//
// ⚠️ 与 demo 的差异：demo 的贴图原生尺寸 = 控件尺寸（88×124），所以 vertex 里用
// `/ TEXTURE_PIXEL_SIZE` 换算顶点扩张没问题；我们的卡面贴图是 1062×1471 缩到显示尺寸
// （手牌 106×147 / 预览 212×294），直接套用会把顶点按贴图原尺寸撑爆（真机实测：卡牌过大）。
// 所以改为用 uniform `rect_size`（控件显示尺寸）做顶点扩张。
uniform float fov : hint_range(1.0, 179.0) = 60.0;
uniform bool cull_back = false;
uniform float y_rot : hint_range(-180.0, 180.0) = 0.0;
uniform float x_rot : hint_range(-180.0, 180.0) = 0.0;
uniform float inset : hint_range(0.0, 1.0) = 0.0;
uniform vec2 rect_size = vec2(106.0, 147.0);

varying vec2 o;
varying vec3 p;

void vertex() {
	float sin_b = sin(y_rot / 180.0 * PI);
	float cos_b = cos(y_rot / 180.0 * PI);
	float sin_c = sin(x_rot / 180.0 * PI);
	float cos_c = cos(x_rot / 180.0 * PI);
	mat3 inv_rot_mat;
	inv_rot_mat[0][0] = cos_b;
	inv_rot_mat[0][1] = 0.0;
	inv_rot_mat[0][2] = -sin_b;
	inv_rot_mat[1][0] = sin_b * sin_c;
	inv_rot_mat[1][1] = cos_c;
	inv_rot_mat[1][2] = cos_b * sin_c;
	inv_rot_mat[2][0] = sin_b * cos_c;
	inv_rot_mat[2][1] = -sin_c;
	inv_rot_mat[2][2] = cos_b * cos_c;

	float t = tan(fov / 360.0 * PI);
	p = inv_rot_mat * vec3((UV - 0.5), 0.5 / t);
	float v = (0.5 / t) + 0.5;
	p.xy *= v * inv_rot_mat[2].z;
	o = v * inv_rot_mat[2].xy;

	VERTEX += (UV - 0.5) * rect_size * t * (1.0 - inset);
}

void fragment() {
	if (cull_back && p.z <= 0.0) discard;
	vec2 uv = (p.xy / p.z).xy - o;
	COLOR = texture(TEXTURE, uv + 0.5);
	COLOR.a *= step(max(abs(uv.x), abs(uv.y)), 0.5);
}
