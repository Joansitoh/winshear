"""Puts the before and after pictures of tests/vm/Measure-Gains.ps1 side by side for the README. Needs Pillow.
  python tools/pictures.py out/gains"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
root = Path(__file__).resolve().parents[1]; src = Path(sys.argv[1]); font = ImageFont.truetype('C:/Windows/Fonts/segoeuib.ttf', 26)
def pair(name, shot, box, words, stacked=False):
    a, b = (Image.open(src / f).convert('RGB').crop(box) for f in (f'before-{shot}.png', f'extreme/after-{shot}.png')); w, h = a.size; gap, top = 24, 48
    c = Image.new('RGB', (w, (h + top) * 2 + gap) if stacked else (w * 2 + gap, h + top), 'white'); d = ImageDraw.Draw(c)
    for i, (im, t) in enumerate(((a, words[0]), (b, words[1]))):
        x, y = (0, i * (h + top + gap)) if stacked else (i * (w + gap), 0); c.paste(im, (x, y + top)); d.text((x + 4, y + 6), t, font=font, fill=(40, 40, 40))
    c.save(root / 'docs/img' / f'{name}.png', optimize=True); print(name, c.size)
for l, words in (('en', ('Stock Windows', 'With winshear, Extreme')), ('es', ('Windows de serie', 'Con winshear, nivel Extremo'))):
    pair(f'before-after-start-{l}', 'start', (320, 49, 960, 740), words)
    pair(f'before-after-search-{l}', 'search', (253, 49, 1027, 740), words)
    pair(f'before-after-taskbar-{l}', 'desktop', (0, 752, 1280, 800), words, stacked=True)
