"""Create a browsable local index of Flutter review PNGs. Requires Pillow."""
from argparse import ArgumentParser
from html import escape
import json
from pathlib import Path
from urllib.parse import quote
import re

from PIL import Image, ImageDraw


def natural(path):
    return re.sub(r'\d+', lambda m: m.group(0).zfill(6), path.as_posix())


def review(root, width, columns, rows):
    # Originals stay next to their respective test outputs. No network, no
    # external fonts. Thumbnails link back to the matching full-size images.
    out = root / 'sheets'
    files = sorted((p for p in root.rglob('*.png')
                    if not {'sheets', 'preview'}.intersection(p.relative_to(root).parts)),
                   key=natural)
    if not files:
        raise SystemExit('No review PNGs in ' + str(root))
    out.mkdir(parents=True, exist_ok=True)
    h = round(width * 2.18)
    pitch = width + 10
    step = h + 26
    size = rows * columns
    html = ['''<!doctype html><html lang="zh"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Ledger · 界面检查</title>
<style>body{background:#151619;color:#f4f5f6;font:15px system-ui;margin:3vw}
section{display:grid;grid-template-columns:repeat(auto-fit,minmax(185px,1fr));gap:14px}
img{width:100%;display:block;margin:8px 0}a{color:inherit;text-decoration:none;overflow-wrap:anywhere}
a:hover{color:#94c8ff}small{color:#b7bbc1}h2{margin-top:2.5em}
summary{cursor:pointer;color:#94c8ff;font-size:13px;margin-top:6px}
details{overflow-wrap:anywhere}li{margin:8px 0}ul{padding-left:16px}
input{background:#282a30;color:white;border:0;padding:12px;border-radius:12px;width:min(90%,360px)}
</style>''',
            f'<h1>Ledger · {len(files)} 张界面截图</h1><p>点开查看原图</p>']
    html.append('''<input type="search" aria-label="筛选页面" placeholder="搜索页面或控件"
      oninput="for(const a of document.querySelectorAll('article'))a.hidden=!a.textContent.toLowerCase().includes(this.value.trim().toLowerCase());
      for(const g of document.querySelectorAll('section')) g.previousElementSibling.hidden=!g.querySelector('article:not([hidden])')">''')
    for start in range(0, len(files), size):
        group = files[start:start + size]
        page = start // size + 1
        sheet = f'{page:02}.jpg'
        html.append(f'<h2><a href="{sheet}">第 {page} 组</a></h2><section>')
        canvas = Image.new('RGB', (pitch * columns, step * ((len(group) + columns - 1) // columns)), '#42454b')
        draw = ImageDraw.Draw(canvas)
        for i, path in enumerate(group):
            ref = f'{start + i + 1:03}'
            original = path.relative_to(root).as_posix()
            x = i % columns * pitch + 5
            y = i // columns * step
            with Image.open(path) as source:
                dims = f'{source.width} × {source.height}'
                source.thumbnail((width, h), Image.Resampling.LANCZOS)
                canvas.paste(source, (x + (width - source.width)//2, y + 21))
                source.convert('RGB').save(out / f'thumb-{ref}.jpg', quality=92)
            draw.text((x, y + 4), ref, fill='white')
            html.append(f'<article><a href="../{quote(original)}"><small>{ref} · {dims}</small>'
                        f'<img src="thumb-{ref}.jpg" loading="lazy" alt="{ref}">{escape(original)}</a>')
            if (record := path.with_suffix('.json')).exists():
                records = json.loads(record.read_text(encoding='utf-8'))
                if isinstance(records, list):
                    targets = [r for r in records if isinstance(r, dict) and 'hits' in r and 'b' in r]
                    if targets:
                        html.append(f'<details><summary>触区 · {len(targets)}</summary>'
                                    '<small>中心、右、左、下、上。0 包含被弹窗覆盖的底层控件。</small><ul>')
                        for r in targets:
                            name = str(r.get('key') or r.get('label') or '控件')
                            html.append(f'<li>{escape(name)}<br><small>{escape(str(r["b"]))} '
                                        f'· {escape(str(r["hits"]))}</small></li>')
                        html.append('</ul></details>')
            html.append('</article>')
        html.append('</section>')
        canvas.save(out / sheet, quality=93, subsampling=0)
    (out / 'index.html').write_text(''.join(html) + '</html>', encoding='utf-8')
    (out / 'files.txt').write_text(''.join(
        f'{i:03} {p.relative_to(root).as_posix()}\n' for i, p in enumerate(files, 1)), encoding='utf-8')
    print(len(files), 'frames', out / 'index.html')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path)
    parser.add_argument('--width', type=int, default=192)
    parser.add_argument('--columns', type=int, default=6)
    parser.add_argument('--rows', type=int, default=3)
    args = parser.parse_args()
    if not (100 <= args.width <= 512 and 1 <= args.columns <= 8 and 1 <= args.rows <= 8):
        parser.error('Use 100-512px width and 1-8 columns and rows')
    review(args.root, args.width, args.columns, args.rows)
