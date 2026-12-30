"""Draws the pictures of the install window: background.png, background@2x.png
and volume.icns. Run it after a change here and commit what it writes:

    pip install numpy pillow && python3 apps/macos-native/dmg/draw.py

The background is the night sky of getkore.xyz, still: the same stars drawn by
the same rules, with the site's title font and a shooting star for the arrow.

One background serves both appearances, because a disk image can hold only one.
Finder writes the names under the icons itself, over a picture always in black
(macOS 27, light and dark alike), so each name gets a grey plate to be read on.
"""

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from window import (
    APPLICATIONS_X,
    ICON_Y,
    KORE_X,
    NAME_Y,
    PICTURE_HEIGHT,
    PICTURE_WIDTH,
    WIDTH,
)

HERE = Path(__file__).parent
MARK = HERE.parent / 'KoreMac/Resources/AppIconMac.icon/Assets/mark.png'
FONT = HERE / 'InstrumentSerif-Regular.ttf'

SAMPLES = 8  # drawn at 8 samples a point, shipped at 1 and 2
TITLE = 'Drag Kore into Applications'
PLATE = 153 / 255
SKY = (WIDTH, 460)  # the part around the icons, whose seed was picked by eye

# Left, top, right, bottom of what no star may touch.
KEEP_CLEAR = [
    (170, 36, 490, 82),  # the title
    (240, ICON_Y - 14, 420, ICON_Y + 14),  # the shooting star
    (KORE_X - 66, ICON_Y - 66, KORE_X + 66, ICON_Y + 66),
    (APPLICATIONS_X - 66, ICON_Y - 66, APPLICATIONS_X + 66, ICON_Y + 66),
    (KORE_X - 66, NAME_Y - 17, KORE_X + 66, NAME_Y + 15),
    (APPLICATIONS_X - 66, NAME_Y - 17, APPLICATIONS_X + 66, NAME_Y + 66),
]


def site_random(seed):
    """The site's generator (mulberry32), so a seed gives the sky it gives there."""
    while True:
        seed = (seed + 0x6D2B79F5) & 0xFFFFFFFF
        value = ((seed ^ seed >> 15) * (1 | seed)) & 0xFFFFFFFF
        value ^= (value + (value ^ value >> 7) * (61 | value)) & 0xFFFFFFFF
        yield (value ^ value >> 14) / 2**32


def stars(width, height, seed):
    """The site's stars: across, down, radius and brightness of each."""
    draw = site_random(seed)
    for _ in range(round(width * height / 1900)):
        size = next(draw)
        if size > 0.975:
            radius = 1.5 + next(draw)
        elif size > 0.86:
            radius = 0.9 + next(draw) * 0.5
        else:
            radius = 0.4 + next(draw) * 0.5
        next(draw)  # the tint, which is always a white
        depth = 0.35 + next(draw) * 0.65
        across, down = next(draw) * width, next(draw) * height
        if radius > 1.4:
            light = 0.95
        elif radius > 0.85:
            light = 0.6 + next(draw) * 0.35
        else:
            light = 0.35 + next(draw) * 0.4
        for _ in range(4):  # how it moves on the site
            next(draw)
        yield across, down, radius, light * (0.55 + 0.45 * depth)


def clear_of_the_window(across, down, radius):
    reach = radius * 5 if radius > 1.4 else radius + 1
    return not any(
        left - reach < across < right + reach and top - reach < down < bottom + reach
        for left, top, right, bottom in KEEP_CLEAR
    )


def around(across, down, reach_across, reach_down):
    """A slice of the picture around a place, and each sample's distance from it."""
    rows = slice(max(0, int((down - reach_down) * SAMPLES)), int((down + reach_down) * SAMPLES))
    columns = slice(
        max(0, int((across - reach_across) * SAMPLES)), int((across + reach_across) * SAMPLES)
    )
    height, width = rows.stop - rows.start, columns.stop - columns.start
    from_down = (np.arange(height)[:, None] + rows.start + 0.5) / SAMPLES - down
    from_across = (np.arange(width)[None, :] + columns.start + 0.5) / SAMPLES - across
    return (rows, columns), from_across, from_down


def lay(picture, place, shade, cover):
    """Paints a shade over part of the picture; the edges are cut to it."""
    under = picture[place]
    cover = np.clip(cover, 0, 1)[: under.shape[0], : under.shape[1]]
    under += (shade - under) * cover


def star(picture, across, down, radius, light):
    """A dot; a large star also has the site's halo and cross."""
    place, from_across, from_down = around(across, down, radius * 5 + 1, radius * 5 + 1)
    far = np.hypot(from_across, from_down)
    if radius > 1.4:
        arm = radius * 4
        lay(picture, place, 1, light * 0.6 * np.clip(1 - far / (radius * 5), 0, 1))
        for along, beside in ((from_across, from_down), (from_down, from_across)):
            lay(picture, place, 1, light * 0.35 * ((abs(beside) < 0.3) & (abs(along) < arm)))
    lay(picture, place, 1, light * np.clip((radius - far) * SAMPLES + 0.5, 0, 1))


def shooting_star(picture, start, end, down):
    """The arrow: a tail that brightens on its way to the folder."""
    middle, half = (start + end) / 2, (end - start) / 2
    place, from_across, from_down = around(middle, down, half, 2)
    along = (from_across + half) / (2 * half)
    edge = np.clip((0.15 + 0.75 * along - abs(from_down)) * SAMPLES + 0.5, 0, 1)
    lay(picture, place, 1, 0.95 * along * edge)
    star(picture, end, down, 2.8, 1)


def name_plate(picture, across, width=112, height=22):
    """Wide enough for the longest name Finder can write there."""
    place, from_across, from_down = around(across, NAME_Y, width / 2 + 1, height / 2 + 1)
    beyond = np.clip(abs(from_across) - (width - height) / 2, 0, None)
    lay(picture, place, PLATE, (height / 2 - np.hypot(beyond, from_down)) * SAMPLES + 0.5)


def title(picture, baseline, points):
    rows, columns = slice(0, (baseline + points) * SAMPLES), slice(0, WIDTH * SAMPLES)
    layer = Image.new('L', (columns.stop, rows.stop))
    pen = ImageDraw.Draw(layer)
    font, tracking = ImageFont.truetype(str(FONT), points * SAMPLES), -0.02 * points * SAMPLES
    left = (columns.stop - font.getlength(TITLE) - tracking * (len(TITLE) - 1)) / 2
    for index, letter in enumerate(TITLE):
        # Measured on the whole start of the line, so the kerning holds.
        before = font.getlength(TITLE[: index + 1]) - font.getlength(letter)
        pen.text((left + before + tracking * index, baseline * SAMPLES), letter, 255, font, 'ls')
    lay(picture, (rows, columns), 1, np.asarray(layer) / 255 * 0.96)


def background():
    picture = np.zeros((PICTURE_HEIGHT * SAMPLES, PICTURE_WIDTH * SAMPLES), np.float32)
    for found in stars(*SKY, seed=24789):
        if clear_of_the_window(*found[:3]):
            star(picture, *found)
    for found in stars(PICTURE_WIDTH, PICTURE_HEIGHT, seed=20240917):
        if found[0] > SKY[0] + 12 or found[1] > SKY[1] + 12:
            star(picture, *found)
    shooting_star(picture, 246, 390, ICON_Y)
    for across in (KORE_X, APPLICATIONS_X):
        name_plate(picture, across)
    title(picture, baseline=70, points=33)

    for scale, name in ((1, 'background.png'), (2, 'background@2x.png')):
        step = SAMPLES // scale
        size = (PICTURE_HEIGHT * scale, step, PICTURE_WIDTH * scale, step)
        grey = (picture.reshape(size).mean((1, 3)) * 255 + 0.5).astype('uint8')
        image = Image.fromarray(grey).convert('RGB')
        image.save(HERE / name, dpi=(72 * scale, 72 * scale), optimize=True)


def volume_icon():
    """The app's own icon, on the margins macOS leaves around one."""
    mark = Image.open(MARK).convert('RGBA')
    face = Image.new('RGBA', mark.size, (18, 18, 18, 255))
    face.alpha_composite(mark)
    face = face.resize((824, 824), Image.LANCZOS)
    from_centre = np.abs(np.mgrid[0:3296, 0:3296] - 1647.5) / 1648
    corner = np.clip((from_centre - 0.55) / 0.45, 0, None)
    tile = Image.fromarray(((corner**2.5).sum(0) <= 1).astype('uint8') * 255)
    face.putalpha(tile.resize((824, 824), Image.LANCZOS))
    icon = Image.new('RGBA', (1024, 1024))
    icon.alpha_composite(face, (100, 100))
    icon.save(HERE / 'volume.icns')


if __name__ == '__main__':
    background()
    volume_icon()
