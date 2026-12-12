"""Validate paired, nonblank native renders and tile them for human visual inspection."""
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageStat

build = Path(__file__).resolve().parents[1] / "build"
images = build / "Review"
checks = build / "Checks"
checks.mkdir(parents=True, exist_ok=True)
groups = {
    "setup": ["welcome", "cloud", "practice", "connect"],
    "access": ["request", "permission", "retry", "finishing"],
    "stream": ["empty", "stream", "compact", "presentation"],
    "control-access": ["control-local", "settings-control-retry", "lens-control-test", "lens-control-received"],
    "notes": ["brief", "brief-making", "transcript", "original", "edit"],
    "details": ["brief-edit", "call-offer", "editing-tools", "recovered"],
    "controls": ["write", "search", "no-match", "sharing", "remove"],
    "settings": ["settings", "settings-new", "settings-key"],
    "call-access": ["settings-calls-paused"],
    "writing": ["settings-checking", "settings-failed", "settings-missing", "settings-local", "settings-api"],
    "listening": ["lens-dictation", "lens-silent", "lens-unlinked", "lens-captions", "lens-caption-wrap"],
    "calls": ["lens-consent-mic", "lens-call-mic", "lens-consent", "lens-call", "lens-manual", "lens-call-gone"],
    "progress": ["lens-prepare", "lens-finish", "lens-check-call", "lens-grammar", "lens-writing"],
    "text": ["lens-proofread", "lens-translate", "lens-translation", "lens-long", "lens-reply"],
    "feedback": ["lens-result", "lens-place", "lens-done", "lens-interrupted", "lens-build", "lens-error"],
}


def shot(name, theme):
    frame = Image.open(images / f"{name}-{theme}.png").convert("RGBA")
    assert min(frame.size) >= 56 and frame.getbbox(), f"Empty {name}-{theme}"
    flat = Image.new("RGB", frame.size, "#cdd9ec" if theme == "light" else "#0a1020")
    flat.paste(frame, mask=frame.getchannel("A"))
    assert max(ImageStat.Stat(flat).stddev) > 4, f"Low variation: {name}-{theme}"
    return flat


def sheet_for(group, names):
    width = 530 if group != "settings" else 610
    rows = []
    for name in names:
        pair = [shot(name, mode) for mode in ("light", "dark")]
        assert pair[0].size == pair[1].size, f"Size mismatch: {name}"
        assert ImageStat.Stat(ImageChops.difference(*pair)).mean[0] > 15, f"Missing appearance: {name}"
        for image in pair:
            image.thumbnail((width, 1200), Image.Resampling.LANCZOS)
        rows.append((name, pair))
    sheet = Image.new("RGB", (width * 2 + 30, sum(pair[0].height + 33 for _, pair in rows) + 10), "#36425b")
    draw = ImageDraw.Draw(sheet)
    y = 0
    for name, pair in rows:
        draw.text((10, y + 8), name, fill="#ffffff")
        for col, image in enumerate(pair):
            sheet.paste(image, (10 + col * (width + 10) + (width - image.width) // 2, y + 28))
        y += pair[0].height + 33
    sheet.save(checks / f"{group}.jpg", quality=94, subsampling=0)
    print(group, len(names), "appearance pairs")


def identity():
    output = build.parent / ".build"
    sheet = Image.new("RGB", (760, 284))
    menu = Image.open(output / "Sona.marks/Menu.tiff").convert("RGBA").getchannel("A")
    assert menu.getbbox() and menu.size in [(21, 19), (42, 38)]
    menu = menu.resize((21, 19), Image.Resampling.LANCZOS)
    tiles = []
    for side in (16, 32, 128, 256, 512):
        for suffix, factor in [("", 1), ("@2x", 2)]:
            tile = Image.open(output / f"Sona.iconset/icon_{side}x{side}{suffix}.png").convert("RGBA")
            assert tile.size == (side * factor,) * 2 and tile.getbbox()
            assert tile.getpixel((0, 0))[3] == 0, "Tile shadow reaches the outer corner"
            if tile.width in (16, 32, 64, 128, 1024):
                tile.thumbnail((128, 128), Image.Resampling.LANCZOS)
                tiles.append(tile)
    for row, (mode, base, ink) in enumerate([("light", "#f5f7fb", "#171b24"), ("dark", "#10131b", "#f4f6ff")]):
        y = row * 142
        sheet.paste(base, (0, y, 760, y + 142))
        sheet.paste(ink, (24, y + 61, 45, y + 80), menu)
        enlarged = menu.resize((105, 95), Image.Resampling.NEAREST)
        sheet.paste(ink, (68, y + 23, 173, y + 118), enlarged)
        mark = Image.open(output / f"Sona.marks/Sona-{mode}.png").convert("RGBA")
        mark.thumbnail((100, 100), Image.Resampling.LANCZOS)
        sheet.paste(mark, (201, y + 21), mark)
        x = 314
        for tile in tiles:
            sheet.paste(tile, (x, y + (142 - tile.height) // 2), tile)
            x += tile.width + 8
    sheet.save(checks / "identity.png")
    print("Menu template, transparent marks and ten icon sizes checked")


def validate():
    expected = {f"{name}-{mode}.png" for names in groups.values() for name in names for mode in ("light", "dark")}
    actual = {item.name for item in images.glob("*.png")}
    assert actual == expected, f"Unpaired or unreviewed: {actual ^ expected}"
    for group, names in groups.items():
        sheet_for(group, names)
    identity()


if __name__ == "__main__":
    validate()
