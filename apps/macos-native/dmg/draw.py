"""Draws the pictures of the install window: background.png, background@2x.png
and volume.icns. Run it after a change here and commit what it writes;
the ribbon is shaped by eye around window.py's places, so look at the result:

    pip install numpy scipy pillow && python3 apps/macos-native/dmg/draw.py

One background serves both appearances, because a disk image can hold only one.
Finder writes the names under the icons itself, black on a light Mac and white
on a dark one, so the ground there is the mid grey on which both read (LABEL).
"""

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.ndimage import gaussian_filter

from window import APPLICATIONS_X, ICON_Y, KORE_X, PICTURE_HEIGHT, WIDTH

HERE = Path(__file__).parent
MARK = HERE.parent / 'KoreMac/Resources/AppIconMac.icon/Assets/mark.png'
FONT = HERE.parents[1] / 'ios-native/KoreNative/Resources/Fonts/Inter-SemiBold.ttf'

SAMPLES = 4  # drawn at 4 samples a point, shipped at 1 and 2
CENTRE = (KORE_X + APPLICATIONS_X) / 2
LABEL = 0.454


def smooth(start, end, value):
    ratio = np.clip((value - start) / (end - start), 0, 1)
    return ratio * ratio * (3 - 2 * ratio)


def unit(*vector):
    return np.array(vector) / np.linalg.norm(vector)


def ground(across, down):
    """Night at the top, the names' mid grey below the icons, light at the foot."""
    heights = [0, 90, 190, 250, 262, 300, 340, 420]
    greys = [0.055, 0.10, 0.24, 0.442, LABEL, LABEL, 0.50, 0.60]
    glow = np.exp(-(((across - CENTRE) / 300) ** 2 + ((down - 420) / 120) ** 2))
    return np.interp(down, heights, greys) + 0.05 * glow


def ribbon(shape):
    """The band of Kore's mark: flat behind each icon, one half turn between
    them, sweeping out of the window past them. Returns its shade, its soft-edged
    mask and its hard one."""
    along = np.linspace(-140, WIDTH + 140, 18000)
    side = np.linspace(-1, 1, 2400)[None, :]
    past = np.clip(np.abs(along - CENTRE) - 138, 0, None) * np.sign(along - CENTRE)
    middle = ICON_Y - 4 + 2 * np.sin((along - CENTRE) / WIDTH * 2 * np.pi) - past**3 * 3.7e-5
    half = (51 + np.abs(past) ** 3 * 1.7e-5)[:, None]
    turn = np.pi * smooth(212, 404, along)
    turn += 0.34 * np.sin((along - CENTRE) / 150) * np.exp(-(((along - CENTRE) / 260) ** 2))

    slope = np.gradient(middle, along)
    length = np.hypot(1, slope)
    normal_x, normal_y = (-slope / length)[:, None], (1 / length)[:, None]
    # The sheet curls a little across, so the light rolls over it.
    curl = 0.42
    angle = turn[:, None] + curl * side
    offset = (np.sin(angle) - np.sin(turn)[:, None]) / curl * half
    depth = (np.cos(turn)[:, None] - np.cos(angle)) / curl * half
    twist = np.gradient(turn, along)[:, None] * half * side

    facing = np.stack(
        [
            -normal_x * np.sin(angle) - twist * 0.55,
            -normal_y * np.sin(angle),
            np.cos(angle),
        ],
        -1,
    )
    facing /= np.linalg.norm(facing, axis=-1, keepdims=True)
    facing *= np.sign(facing[..., 2:3] + 1e-9)
    key, fill = unit(-0.45, -0.72, 0.53), unit(0.75, 0.35, 0.55)
    shade = (
        0.13
        + 0.62 * np.clip(facing @ key, 0, 1) ** 1.15
        + 0.16 * np.clip(facing @ fill, 0, 1)
        + 0.16 * np.clip(facing @ unit(*(key + [0, 0, 1])), 0, 1) ** 14
    )
    shade *= (1 - 0.16 * smooth(500, 620, along))[:, None]
    shade *= (1 + 0.05 * smooth(330, 200, along))[:, None]

    rows, columns = shape
    column = np.round((along[:, None] + normal_x * offset) * SAMPLES - 0.5).astype(int)
    row = np.round((middle[:, None] + normal_y * offset) * SAMPLES - 0.5).astype(int)
    inside = (column >= 0) & (column < columns) & (row >= 0) & (row < rows)
    pixel = (row * columns + column)[inside]
    nearest_last = np.argsort(depth[inside], kind='stable')
    colour, mask = np.zeros(rows * columns), np.zeros(rows * columns)
    colour[pixel[nearest_last]] = shade[inside][nearest_last]
    mask[pixel] = 1
    colour, mask = colour.reshape(shape), mask.reshape(shape)
    soft = gaussian_filter(mask, 0.6)
    return gaussian_filter(colour * mask, 0.6) / np.maximum(soft, 1e-3), soft, mask


def lettering(shape):
    """The title and the arrow head, as a mask."""
    layer = Image.new('L', (shape[1], shape[0]))
    pen = ImageDraw.Draw(layer)
    font = ImageFont.truetype(str(FONT), 21 * SAMPLES)
    title, tracking = 'Drag Kore into Applications', -0.027 * 21 * SAMPLES
    left = CENTRE * SAMPLES - (font.getlength(title) + tracking * (len(title) - 1)) / 2
    for index, letter in enumerate(title):
        # Measured on the whole start of the line, so the kerning holds.
        place = font.getlength(title[: index + 1]) - font.getlength(letter)
        pen.text((left + place + tracking * index, 66 * SAMPLES), letter, 255, font, 'ls')
    head = [(352, ICON_Y - 8), (360, ICON_Y), (352, ICON_Y + 8)]
    corners = [(across * SAMPLES, down * SAMPLES) for across, down in head]
    pen.line(corners, 255, round(2.6 * SAMPLES))
    reach = 1.3 * SAMPLES
    for across, down in corners:
        pen.ellipse((across - reach, down - reach, across + reach, down + reach), 255)
    return np.asarray(layer) / 255


def background():
    shape = (PICTURE_HEIGHT * SAMPLES, WIDTH * SAMPLES)
    down, across = (np.mgrid[0 : shape[0], 0 : shape[1]] + 0.5) / SAMPLES
    shade, soft, mask = ribbon(shape)
    shadow = 0.42 * gaussian_filter(np.roll(mask, 13 * SAMPLES, 0), 15 * SAMPLES)
    shadow += 0.22 * gaussian_filter(np.roll(mask, 3 * SAMPLES, 0), 3 * SAMPLES)
    shadow *= 1 - smooth(255, 265, down)  # none where the names are written
    picture = ground(across, down) * (1 - shadow) * (1 - soft) + shade * soft

    random = np.random.default_rng(7)
    ink = lettering(shape)
    for scale, name in ((1, 'background.png'), (2, 'background@2x.png')):
        step = SAMPLES // scale
        size = (PICTURE_HEIGHT * scale, step, WIDTH * scale, step)
        grain = gaussian_filter(random.normal(size=(size[0], size[2])), 0.55)
        grey = picture.reshape(size).mean((1, 3)) + grain / grain.std() * 2.6 / 255
        letters = ink.reshape(size).mean((1, 3))
        grey = np.clip(grey * (1 - letters) + 0.965 * letters, 0, 1)
        image = Image.fromarray((grey * 255 + 0.5).astype('uint8')).convert('RGB')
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
