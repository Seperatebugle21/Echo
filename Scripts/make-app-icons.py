#!/usr/bin/env python3
"""Builds Echo's alternate app icons from Design/AppIcons/<id>.png (1024×1024).

  iOS:     Echo.swiftpm/Assets.xcassets/AppIcon-<Name>.appiconset and AppIconPreview-<id>.imageset
  Android: mipmap-*/ic_launcher_<id>(.png|_round.png|_layer.png), mipmap-anydpi-v26/ic_launcher_<id>.xml
           and Android/web/app-icons/<id>.png for the picker in Settings (copied to public/ by prepare-web).

Run from the repository root: python3 Scripts/make-app-icons.py
"""
import json
import os
import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, 'Design', 'AppIcons')
ASSETS = os.path.join(ROOT, 'Echo.swiftpm', 'Assets.xcassets')
RES = os.path.join(ROOT, 'Android', 'android', 'app', 'src', 'main', 'res')
PUBLIC = os.path.join(ROOT, 'Android', 'web', 'app-icons')

# id → iOS alternate icon name. "classic" is the primary icon (AppIcon).
ICONS = {
    'classic': None, 'waves': 'AppIcon-Waves', 'forward': 'AppIcon-Forward', 'ripple': 'AppIcon-Ripple',
    'fade': 'AppIcon-Fade', 'cassette': 'AppIcon-Cassette', 'play': 'AppIcon-Play', 'headphones': 'AppIcon-Headphones',
    'valley': 'AppIcon-Valley', 'vinyl': 'AppIcon-Vinyl', 'notes': 'AppIcon-Notes', 'pulse': 'AppIcon-Pulse', 'letter': 'AppIcon-Letter',
}
DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}


def write_json(path, data):
    with open(path, 'w') as f:
        f.write(json.dumps(data, indent=2, separators=(',', ' : ')) + '\n')


def rounded(img, radius_fraction, circle=False):
    size = img.size[0]
    mask = Image.new('L', (size * 4, size * 4), 0)
    draw = ImageDraw.Draw(mask)
    if circle:
        draw.ellipse((0, 0, size * 4 - 1, size * 4 - 1), fill=255)
    else:
        draw.rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius=int(size * 4 * radius_fraction), fill=255)
    mask = mask.resize((size, size), Image.LANCZOS)
    out = img.convert('RGBA')
    out.putalpha(mask)
    return out


def adaptive_layer(img, px):
    """The whole icon at 76 of 108 dp, the edges stretched outwards: the launcher's mask (72 dp) shows all of it."""
    inner = round(px * 76 / 108)
    pad = (px - inner) // 2
    small = np.asarray(img.convert('RGB').resize((inner, inner), Image.LANCZOS))
    padded = np.pad(small, ((pad, px - inner - pad), (pad, px - inner - pad), (0, 0)), mode='edge')
    return Image.fromarray(padded)


def main():
    os.makedirs(PUBLIC, exist_ok=True)
    for icon_id, ios_name in ICONS.items():
        src = Image.open(os.path.join(SOURCE, icon_id + '.png')).convert('RGB')
        assert src.size == (1024, 1024), icon_id

        # iOS
        if ios_name:
            folder = os.path.join(ASSETS, ios_name + '.appiconset')
            os.makedirs(folder, exist_ok=True)
            src.save(os.path.join(folder, 'icon.png'), optimize=True)
            write_json(os.path.join(folder, 'Contents.json'), {
                'images': [{'filename': 'icon.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}],
                'info': {'author': 'xcode', 'version': 1},
            })
        preview = os.path.join(ASSETS, 'AppIconPreview-' + icon_id + '.imageset')
        os.makedirs(preview, exist_ok=True)
        src.resize((240, 240), Image.LANCZOS).save(os.path.join(preview, 'preview.png'), optimize=True)
        write_json(os.path.join(preview, 'Contents.json'), {
            'images': [{'filename': 'preview.png', 'idiom': 'universal', 'scale': '3x'}],
            'info': {'author': 'xcode', 'version': 1},
        })

        # Android
        src.resize((192, 192), Image.LANCZOS).save(os.path.join(PUBLIC, icon_id + '.png'), optimize=True)
        if icon_id == 'classic':
            continue  # Android's own ic_launcher (with its monochrome layer) is the classic icon.
        for density, scale in DENSITIES.items():
            folder = os.path.join(RES, 'mipmap-' + density)
            legacy = src.resize((round(48 * scale), round(48 * scale)), Image.LANCZOS)
            rounded(legacy, 0.18).save(os.path.join(folder, f'ic_launcher_{icon_id}.png'), optimize=True)
            rounded(legacy, 0, circle=True).save(os.path.join(folder, f'ic_launcher_{icon_id}_round.png'), optimize=True)
            adaptive_layer(src, round(108 * scale)).save(os.path.join(folder, f'ic_launcher_{icon_id}_layer.png'), optimize=True)
        xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
               '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
               f'    <background android:drawable="@mipmap/ic_launcher_{icon_id}_layer" />\n'
               '    <foreground android:drawable="@android:color/transparent" />\n'
               '</adaptive-icon>\n')
        for name in (f'ic_launcher_{icon_id}.xml', f'ic_launcher_{icon_id}_round.xml'):
            with open(os.path.join(RES, 'mipmap-anydpi-v26', name), 'w') as f:
                f.write(xml)
    print('Made', len(ICONS), 'icons')


if __name__ == '__main__':
    main()
