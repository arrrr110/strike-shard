#!/usr/bin/env python3
"""裁切结算特效素材 → data/assets/effects/（可复现，2026-12-18）。

素材归口纪律（AGENTS.md 关键约束 4）：原始素材包只作素材库，运行时只引用 data/。
这个脚本把「确定要用」的特效从素材库加工成游戏直接可用的水平条带序列帧。

用法（本机系统 python3 没有 Pillow，用 sprite_pipeline 的 venv）：
    dodge_the_creeps_2d_assets/sprite_pipeline/.venv/bin/python tools/cut_effects.py

加工规则：
  · 刀光（CraftPix Magic Slash Effects，每帧 800×600 单张 PNG）：
      1) 按「整段动画的 alpha 并集包围盒」统一裁切（各帧对位不漂）；
      2) 预乘 alpha 后 LANCZOS 缩到 SCALE 倍（不产生黑边）；
      3) 横向拼成一条 strip：宽 = 帧数 × 单帧宽，高 = 单帧高。
  · 爆炸（Tiny Swords Explosions.png）：已是 9 帧 ×192² 横条，原样复制改名。

输出（帧数 / 单帧尺寸见脚本末尾打印，运行时的帧数表在 scripts/vfx.gd）：
    data/assets/effects/slash_{fire,water,ultimate,double_wind,lightning,poisonous}.png
    data/assets/effects/explosion.png
"""

from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SLASH_PACK = ROOT / "dodge_the_creeps_2d_assets/craftpix-net-837255-free-magic-slash-effects-asset-pack"
EXPLOSION_SRC = ROOT / "dodge_the_creeps_2d_assets/Tiny Swords (Update 010)/Effects/Explosion/Explosions.png"
OUT_DIR = ROOT / "data/assets/effects"

# 素材包目录名 → 输出文件名
SLASH_SOURCES = {
    "Fire Slash": "slash_fire.png",
    "Water Slash": "slash_water.png",
    "Ultimate Slash": "slash_ultimate.png",
    "Double Wind Slashes": "slash_double_wind.png",
    "Lightning Slash": "slash_lightning.png",
    "Poisonous Slashes": "slash_poisonous.png",
}
SCALE = 0.25


def _resize_premultiplied(im: Image.Image, size: tuple[int, int]) -> Image.Image:
    """RGBA 缩放：先预乘 alpha 再 LANCZOS，最后反预乘，避免透明区 RGB=0 渗成黑边。"""
    a = np.asarray(im, dtype=np.float32) / 255.0
    alpha = a[..., 3:4]
    pm = np.concatenate([a[..., :3] * alpha, alpha], axis=-1)
    pm_im = Image.fromarray((pm * 255.0 + 0.5).astype(np.uint8), "RGBA")
    out = np.asarray(pm_im.resize(size, Image.LANCZOS), dtype=np.float32) / 255.0
    oa = out[..., 3:4]
    safe = np.where(oa > 1e-4, oa, 1.0)
    rgb = np.where(oa > 1e-4, out[..., :3] / safe, 0.0)
    res = np.concatenate([rgb, oa], axis=-1)
    return Image.fromarray((np.clip(res, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8), "RGBA")


def build_slash(name: str, out_name: str) -> None:
    frame_paths = sorted((SLASH_PACK / name / "PNG").glob("*.png"))
    if not frame_paths:
        raise SystemExit(f"找不到帧：{SLASH_PACK / name / 'PNG'}")
    frames = [Image.open(p).convert("RGBA") for p in frame_paths]

    # 整段动画的 alpha 并集包围盒：所有帧裁同一个矩形，动画对位才不会漂
    boxes = [f.getchannel("A").getbbox() for f in frames]
    boxes = [b for b in boxes if b is not None]
    x0 = min(b[0] for b in boxes)
    y0 = min(b[1] for b in boxes)
    x1 = max(b[2] for b in boxes)
    y1 = max(b[3] for b in boxes)

    tw = max(1, int(round((x1 - x0) * SCALE)))
    th = max(1, int(round((y1 - y0) * SCALE)))
    strip = Image.new("RGBA", (tw * len(frames), th), (0, 0, 0, 0))
    for i, f in enumerate(frames):
        cell = _resize_premultiplied(f.crop((x0, y0, x1, y1)), (tw, th))
        strip.paste(cell, (i * tw, 0))

    out_path = OUT_DIR / out_name
    strip.save(out_path, optimize=True)
    print(f"{out_name}: {len(frames)} 帧 × {tw}×{th}（源包围盒 {x1 - x0}×{y1 - y0}）→ {strip.size[0]}×{strip.size[1]}")


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    for name, out_name in SLASH_SOURCES.items():
        build_slash(name, out_name)

    # 爆炸：Tiny Swords 已经是 9 帧 ×192² 横条，原样复制（只改名）
    expl = Image.open(EXPLOSION_SRC).convert("RGBA")
    expl.save(OUT_DIR / "explosion.png", optimize=True)
    print(f"explosion.png: {expl.size[0] // 192} 帧 × 192×192（原样复制）→ {expl.size[0]}×{expl.size[1]}")


if __name__ == "__main__":
    main()
