"""Google Play images: python3 gen.py && node shoot.js (see ../README.md).

The phone screenshots frame the app's own screens, rendered from the store previews in
android/app/src/debug/.../ui/StorePreviews.kt into screens/. The feature graphic and the icon come from
design/AppIcon.svg. The screenshots and the feature graphic are drawn at a third of their size: the
screenshots are shot at 3x, the feature graphic zoomed 3x, so it comes out exactly 1024 x 500.
"""
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
ICON = (HERE.parent.parent / "AppIcon.svg").read_text()

SHOTS = [
    ("1-keypad", "Your office extension<br>on your Android phone"),
    ("2-incoming", "Rings even when<br>the app is closed"),
    ("3-in-call", "Bluetooth, speaker,<br>mute and hold"),
    ("4-recents", "Every call, with<br>missed-call alerts"),
    ("5-account", "Sign in with your extension<br>or a setup link"),
    ("6-extensions", "See who's free<br>before you call"),
    ("7-recordings", "Listen to your<br>recorded calls"),
]

# Android's status bar over the screen: the time, then Wi-Fi and battery, with the camera hole in the middle.
STATUS = """<div class="status"><span>12:45</span><i class="cam"></i><span class="sicons">
<svg width="13" height="11" viewBox="0 0 24 20"><path fill="#fff" d="M12 20 0 5.6A17.6 17.6 0 0 1 12 1a17.6 17.6 0 0 1 12 4.6z"/></svg>
<svg width="8" height="12" viewBox="0 0 12 20"><rect x="3.5" y="0" width="5" height="2" rx="1" fill="#fff"/><rect x="1" y="2" width="10" height="18" rx="2" fill="#fff"/></svg>
</span></div>"""


def page(name, body, width, height, zoom=1):
    return f"""<!DOCTYPE html><html><head><meta charset="utf-8"><link rel="stylesheet" href="style.css">
<style>:root{{--W:{width}px;--H:{height}px}}html{{zoom:{zoom}}}</style><title>{name}</title></head><body>{body}</body></html>"""


def screenshot(name, caption):
    return page(name, f"""<div class="canvas">
<div class="cap">{caption}</div>
<div class="phone"><div class="screen">{STATUS}<img src="screens/{name}.png" alt=""></div></div>
</div>""", 360, 640)


def feature_graphic():
    icon = re.sub(r'width="1024" height="1024"', 'width="150" height="150"', ICON, count=1)
    return page("feature", f"""<div class="canvas feature">
<div class="ficon">{icon}</div>
<div class="ftext"><div class="fname">Simple Sip Phone</div>
<div class="ftag">Your office PBX extension on your Android phone.<br>Rings even when the app is closed.</div></div>
<div class="fphone"><div class="screen">{STATUS}<img src="screens/2-incoming.png" alt=""></div></div>
</div>""", 1024 / 3, 500 / 3, zoom=3)


def icon512():
    icon = re.sub(r'width="1024" height="1024"', 'width="512" height="512"', ICON, count=1)
    return page("icon", f'<div class="iconpage">{icon}</div>', 512, 512)


if __name__ == "__main__":
    for name, caption in SHOTS:
        (HERE / f"shot-{name}.html").write_text(screenshot(name, caption))
    (HERE / "feature.html").write_text(feature_graphic())
    (HERE / "icon.html").write_text(icon512())
    print("wrote", len(SHOTS) + 2, "pages")
