"""Writes the Mac's disk image, with its install window, from a signed app:

    python3 apps/macos-native/dmg/build.py "Kore Native.app" Kore-1.2.3.dmg

It needs a Mac and requirements.txt. dmgbuild writes the window straight into
the image's .DS_Store: no Finder and no screen.
"""

import subprocess
import sys
import tempfile
from pathlib import Path

import dmgbuild
from ds_store import DSStore

from window import APPLICATIONS_X, HEIGHT, ICON_Y, KORE_X, TITLE_BAR, WIDTH

HERE = Path(__file__).resolve().parent


def build(app: Path, image: Path) -> None:
    """The compressed image, with the app and a link to Applications."""
    volume = None

    def mounted(mount_point, _options):
        nonlocal volume
        volume = Path(mount_point)

    def progress(event):
        if event == {'type': 'operation::finished', 'operation': 'dsstore::create'}:
            write_names_in_white(volume)

    dmgbuild.build_dmg(
        str(image),
        'Kore',
        settings={
            'format': 'UDZO',
            'files': [str(app)],
            'symlinks': {'Applications': '/Applications'},
            'icon': str(HERE / 'volume.icns'),
            # background@2x.png, beside it, goes in the same picture.
            'background': str(HERE / 'background.png'),
            'window_rect': ((200, 160), (WIDTH, HEIGHT + TITLE_BAR)),
            'icon_size': 128,
            'text_size': 13,
            'icon_locations': {
                app.name: (KORE_X, ICON_Y),
                'Applications': (APPLICATIONS_X, ICON_Y),
            },
            'create_hook': mounted,
        },
        callback=progress,
    )


def write_names_in_white(volume: Path) -> None:
    """Finder picks the ink of the names from the colour behind the picture,
    which dmgbuild leaves white: black names, unreadable on the night sky."""
    with DSStore.open(str(volume / '.DS_Store'), 'r+') as store:
        view = store['.']['icvp']
        for part in ('Red', 'Green', 'Blue'):
            view[f'backgroundColor{part}'] = 0.0
        store['.']['icvp'] = view


def check(app_name: str, image: Path) -> None:
    """The window's files are in the image, and the copied app is still sealed."""
    with tempfile.TemporaryDirectory() as folder:
        attach = ['hdiutil', 'attach', image, '-readonly', '-nobrowse', '-mountpoint', folder]
        subprocess.run(attach, check=True, stdout=subprocess.DEVNULL)
        try:
            for name in ('.DS_Store', '.background.tiff', '.VolumeIcon.icns', 'Applications'):
                if not (Path(folder) / name).exists():
                    sys.exit(f'::error::the disk image has no {name}')
            # dmgbuild doesn't look at whether SetFile gave the disk its own icon.
            custom_icon = subprocess.check_output(['GetFileInfo', '-aC', folder], text=True)
            if custom_icon.strip() != '1':
                sys.exit('::error::the disk image does not show its icon')
            seal = ['codesign', '--verify', '--deep', '--strict', Path(folder) / app_name]
            subprocess.run(seal, check=True)
        finally:
            subprocess.run(['hdiutil', 'detach', folder, '-force'], stdout=subprocess.DEVNULL)


if __name__ == '__main__':
    app, image = (Path(argument).resolve() for argument in sys.argv[1:])
    build(app, image)
    check(app.name, image)
