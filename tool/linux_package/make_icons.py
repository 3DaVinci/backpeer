#!/usr/bin/env python3
"""Значки приложения из фирменного стиля (`docs/brand/`, задача С.1.4).

    python3 tool/linux_package/make_icons.py

Геометрия — `docs/brand/icon.svg` (белая скруглённая подложка со знаком
«10 из 20»), цвета — `docs/brand/colors.md`. Пишет значки для всех трёх ОС:

- `apps/app/linux/icons/` — `backpeer.svg`, `backpeer-<N>.png` (hicolor, 16–512),
  `backpeer-tray.png` (знак без подложки для трея) и значки состояния
  `backpeer-tray-active|attention|paused.png` с кружком обмена, сбоя и паузы;
- `apps/app/macos/Runner/Assets.xcassets/AppIcon.appiconset/` — `app_icon_<N>.png`;
- `apps/app/windows/runner/resources/app_icon.ico` и значки трея
  `resources/tray/backpeer-tray*.ico`.

Нужен Pillow.
"""

import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parents[2]
LINUX = ROOT / "apps/app/linux/icons"
MACOS = ROOT / "apps/app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
WINDOWS = ROOT / "apps/app/windows/runner/resources"
WINDOWS_TRAY = WINDOWS / "tray"
ON, OFF, BG = "#0f6b5c", "#c9d2cd", "#ffffff"
# Значки состояния трея (задача 5.6.2): обмен, сбой, пауза.
BADGE_ACTIVE, BADGE_ATTENTION, BADGE_PAUSED = "#1b66d1", "#b3261e", "#8a5a00"
LINUX_SIZES = [16, 24, 32, 48, 64, 128, 256, 512]
MACOS_SIZES = [16, 32, 64, 128, 256, 512, 1024]
ICO_SIZES = [16, 32, 48, 64, 128, 256]


def cells():
    for row in range(4):
        for col in range(5):
            yield row, col, (row + col) % 2 == 0


def draw_mark(draw, unit):
    for row, col, filled in cells():
        x = (2 + col * 4) * unit
        y = (4 + row * 4) * unit
        draw.rounded_rectangle(
            [x, y, x + 3 * unit, y + 3 * unit],
            radius=0.6 * unit,
            fill=ON if filled else OFF,
        )


def svg() -> str:
    # Поле 23×23, как docs/brand/icon.svg: подложка со скруглением 4 и знаком.
    rects = "\n".join(
        f'  <rect x="{2 + col * 4}" y="{4 + row * 4}" width="3" height="3" '
        f'rx="0.6" fill="{ON if on else OFF}"/>'
        for row, col, on in cells()
    )
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 23 23">\n'
        f'  <rect width="23" height="23" rx="4" fill="{BG}"/>\n'
        f"{rects}\n</svg>\n"
    )


def png(size, background, full_bleed=False):
    scale = 8
    big = size * scale
    image = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    unit = big / 23
    if background:
        if full_bleed:
            draw.rectangle([0, 0, big - 1, big - 1], fill=BG)
        else:
            draw.rounded_rectangle(
                [0, 0, big - 1, big - 1], radius=4 * unit, fill=BG
            )
    draw_mark(draw, unit)
    return image.resize((size, size), Image.LANCZOS)


def draw_badge(draw, big, color, symbol):
    """Кружок состояния в правом нижнем углу знака трея.

    Знак остаётся узнаваемым, а цвет и символ видны и в панели 16–24 px:
    обмен, сбой или пауза.
    """
    unit = big / 23
    cx = cy = big * 0.78
    r = big * 0.20
    # Светлая окантовка: кружок читается и на светлой, и на тёмной панели.
    ring = 0.55 * unit
    draw.ellipse(
        [cx - r - ring, cy - r - ring, cx + r + ring, cy + r + ring],
        fill=BG,
    )
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=color)
    if symbol == "!":
        draw.rounded_rectangle(
            [cx - 0.5 * unit, cy - 1.5 * unit, cx + 0.5 * unit, cy + 0.3 * unit],
            radius=0.5 * unit,
            fill=BG,
        )
        draw.ellipse(
            [cx - 0.5 * unit, cy + 0.9 * unit, cx + 0.5 * unit, cy + 1.9 * unit],
            fill=BG,
        )
    elif symbol == "II":
        for dx in (-0.9, 0.2):
            draw.rounded_rectangle(
                [
                    cx + dx * unit,
                    cy - 1.3 * unit,
                    cx + (dx + 0.7) * unit,
                    cy + 1.3 * unit,
                ],
                radius=0.2 * unit,
                fill=BG,
            )
    elif symbol == "arrows":
        width = 0.45 * unit
        for dx, up in ((-0.8, True), (0.8, False)):
            x = cx + dx * unit
            y0, y1 = (cy + 1.3 * unit, cy - 1.3 * unit)
            if not up:
                y0, y1 = y1, y0
            draw.line([(x, y0), (x, y1)], fill=BG, width=int(max(1, width)))
            tip = y1
            base = y1 + (1.0 * unit if up else -1.0 * unit)
            draw.polygon(
                [
                    (x, tip),
                    (x - 0.7 * unit, base),
                    (x + 0.7 * unit, base),
                ],
                fill=BG,
            )


def tray_png(symbol, color, size=64):
    """Значок трея со знаком и кружком состояния."""
    scale = 8
    big = size * scale
    image = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw_mark(draw, big / 23)
    if symbol is not None:
        draw_badge(draw, big, color, symbol)
    return image.resize((size, size), Image.LANCZOS)


def write_linux():
    LINUX.mkdir(parents=True, exist_ok=True)
    (LINUX / "backpeer.svg").write_text(svg())
    for size in LINUX_SIZES:
        png(size, True).save(LINUX / f"backpeer-{size}.png", optimize=True)
    # Трей: без подложки, панель рисует свой фон.
    png(64, False).save(LINUX / "backpeer-tray.png", optimize=True)
    tray_png("arrows", BADGE_ACTIVE).save(
        LINUX / "backpeer-tray-active.png", optimize=True
    )
    tray_png("!", BADGE_ATTENTION).save(
        LINUX / "backpeer-tray-attention.png", optimize=True
    )
    tray_png("II", BADGE_PAUSED).save(
        LINUX / "backpeer-tray-paused.png", optimize=True
    )


def write_macos():
    MACOS.mkdir(parents=True, exist_ok=True)
    for size in MACOS_SIZES:
        # macOS сам скругляет углы — значок на весь холст, без прозрачности.
        png(size, True, full_bleed=True).save(
            MACOS / f"app_icon_{size}.png", optimize=True
        )


def write_windows():
    WINDOWS.mkdir(parents=True, exist_ok=True)
    frames = [png(size, True) for size in ICO_SIZES]
    frames[-1].save(
        WINDOWS / "app_icon.ico",
        format="ICO",
        sizes=[(s, s) for s in ICO_SIZES],
    )
    # Значки трея Windows: тот же знак и кружок состояния, что в Linux.
    WINDOWS_TRAY.mkdir(parents=True, exist_ok=True)
    states = [
        ("backpeer-tray", None, BG),
        ("backpeer-tray-active", "arrows", BADGE_ACTIVE),
        ("backpeer-tray-attention", "!", BADGE_ATTENTION),
        ("backpeer-tray-paused", "II", BADGE_PAUSED),
    ]
    for name, symbol, color in states:
        tray_png(symbol, color).save(
            WINDOWS_TRAY / f"{name}.ico",
            format="ICO",
            sizes=[(size, size) for size in (16, 24, 32, 48, 64)],
        )


def main():
    write_linux()
    write_macos()
    write_windows()


if __name__ == "__main__":
    main()
