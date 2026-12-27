#!/usr/bin/env python3
"""Assemble a standalone, offline manual from the shipped icon and OCR sample."""
from base64 import b64encode
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parent.parent
text = (root / 'Docs/Guide.template.html').read_text()
with TemporaryDirectory() as work:
    folder = Path(work) / 'AppIcon.iconset'
    run(['/usr/bin/iconutil', '-c', 'iconset', str(root / 'Packaging/AppIcon.icns'), '-o', str(folder)], check=True)
    assets = {'ICON_DATA': folder / 'icon_128x128@2x.png', 'SAMPLE_DATA': root / 'Packaging/OCR-Sample.png'}
    for label, file in assets.items():
        assert text.count(label) == 1
        text = text.replace(label, b64encode(file.read_bytes()).decode('ascii'))
(root / 'Docs/Ctrans-使用与验收指南.html').write_text(text)
