"""Build the offline review from the signed app, XCTest report and actual native renders."""
from base64 import b64encode
from datetime import date
from io import BytesIO
import json
from pathlib import Path
import plistlib
import re
import subprocess
from string import Template
import sys
import xml.etree.ElementTree as XML

from PIL import Image

from check_views import build, groups, images, validate

root = build.parent
app = build / "Sona.app"
binary = app / "Contents/MacOS/Sona"
baseline = build / "Before-1.0.1"
comparison = ("stream", "welcome", "settings", "lens-dictation", "lens-translation", "brief")
chapters = [
    ("Thought Stream", "A sentence, a translation and a call live on the same timeline. Expand a card to edit it, compare the original or make a brief.", [
        ("stream", "Today’s thoughts"), ("empty", "Empty stream"), ("compact", "Compact window"),
        ("write", "Write a thought"), ("edit", "Edit text"), ("search", "Search results"),
        ("no-match", "Empty search"), ("editing-tools", "Proofreading and captions"), ("recovered", "Recovered draft")]),
    ("Control shortcuts", "With shortcuts enabled, Control works in Sona even before Accessibility is granted. Enable it in other apps to dictate into an editor. Test Control checks a real tap without recording audio.", [
        ("control-local", "Sona only"), ("settings-control-retry", "Reconnect Control"),
        ("lens-control-test", "Waiting for a tap"), ("lens-control-received", "Tap received")]),
    ("Voice Lens", "Tap Control to dictate. Tap again to finish or press Escape to discard. Hold and release Control to proofread. The floating panel leaves focus in the editor.", [
        ("lens-dictation", "Dictation"), ("lens-silent", "Waiting for speech"), ("lens-unlinked", "Without shortcuts"),
        ("lens-prepare", "Starting"), ("lens-finish", "Finishing"), ("lens-grammar", "Optional cleanup"),
        ("lens-proofread", "Proofreading"), ("lens-done", "Host undo"), ("lens-result", "Ready to insert"),
        ("lens-place", "Choose a field"), ("lens-interrupted", "Interrupted capture"),
        ("lens-build", "Build sign-in needed"), ("lens-error", "Missing API key")]),
    ("Live captions", "Double-tap Control for subtitles. With Mac audio enabled, active system sound takes priority over the microphone. Presentation mode moves the Lens inside Sona.", [
        ("lens-captions", "Mac audio"), ("lens-caption-wrap", "Rolling lines"), ("presentation", "Presentation mode")]),
    ("Translate & reply", "Tap Control and Option together. Sona checks selected or visible text locally before sending qualifying prose to your writing assistant. Dictate a reply in your own language. Nothing presses Send.", [
        ("lens-translation", "Spanish to English"), ("lens-long", "Scrollable result"), ("lens-translate", "Translating"),
        ("lens-reply", "Voice reply"), ("lens-writing", "Writing a reply"), ("original", "Compare the original")]),
    ("Call notes", "With Recognize calls and Accessibility enabled, Sona can suggest notes for WhatsApp in the background. Answer the call in WhatsApp. Start notes only with everyone’s permission. These are sample states, not a live call.", [
        ("call-offer", "WhatsApp suggestion"), ("settings-calls-paused", "Waiting for Accessibility"),
        ("lens-check-call", "Checking for controls"), ("lens-consent-mic", "Consent · mic only"),
        ("lens-call-mic", "Mic only"), ("lens-call-gone", "Call no longer confirmed"),
        ("lens-consent", "Consent · two inputs"), ("lens-call", "Two inputs"),
        ("lens-manual", "Manual notes"), ("transcript", "Speaker turns")]),
    ("Briefs & agents", "Review decisions, next steps and questions. Share an individual revision with an MCP client. Changing the card revokes access to that revision.", [
        ("brief", "Structured brief"), ("brief-making", "Cancel a request"), ("brief-edit", "Edit a brief"),
        ("sharing", "Sharing confirmation"), ("remove", "Deletion confirmation")]),
    ("First dictation", "The first sentence is a real thought. Try on-device speech, then connect Control for other apps. Skip setup at any time to write instead.", [
        ("welcome", "On-device setup"), ("cloud", "Optional xAI setup"), ("request", "Requesting access"),
        ("practice", "First sentence"), ("finishing", "Finishing the sentence"), ("connect", "Connect Control"),
        ("permission", "Permission recovery"), ("retry", "Try again")]),
    ("Voice & Grok Build", "Choose On this Mac for speech and Grok Build for writing. Test connection checks the CLI login with a sample sentence. No API key is needed for that setup.", [
        ("settings", "Connected to Grok Build"), ("settings-new", "Before permissions"),
        ("settings-checking", "Testing the connection"), ("settings-failed", "Plan limit"),
        ("settings-missing", "CLI not installed"), ("settings-local", "Local writing only"),
        ("settings-api", "Optional xAI API"), ("settings-key", "Keychain controls")]),
]


def inspect_app():
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    subprocess.run(["xcrun", "lipo", binary, "-verify_arch", "arm64", "x86_64"], check=True)
    version = subprocess.check_output(["xcrun", "vtool", "-show-build", binary], text=True)
    assert re.findall(r"\bminos\s+([\d.]+)", version) == ["12.0", "12.0"]
    # Do not list or request any real cards during the signed-binary smoke test.
    messages = [
        {"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25"}},
        {"method": "notifications/initialized"}, {"id": 2, "method": "tools/list"}, {"id": 3, "method": "ping"},
    ]
    stdin = "".join(json.dumps({"jsonrpc": "2.0", **message}) + "\n" for message in messages)
    output = subprocess.check_output([binary, "--mcp"], input=stdin, timeout=10, text=True)
    replies = list(map(json.loads, output.splitlines()))
    assert [r["id"] for r in replies] == [1, 2, 3] and replies[2]["result"] == {}
    assert replies[0]["result"]["serverInfo"]["name"] == "sona"
    assert {t["name"] for t in replies[1]["result"]["tools"]} == {"list_thoughts", "read_thought"}
    return sum(p.stat().st_size for p in app.rglob("*") if p.is_file())


def embed(file):
    data = BytesIO()
    with Image.open(file) as image:
        image.save(data, format="WEBP", lossless=True, method=3)
    return "data:image/webp;base64," + b64encode(data.getvalue()).decode()


def keep_before():
    """Preserve only the synthetic, native views and icon before replacing a build."""
    baseline.mkdir(exist_ok=False)
    sources = [images / f"{name}-{mode}.png" for name in comparison for mode in ("light", "dark")]
    sources.append(root / ".build/Sona.iconset/icon_512x512.png")
    for source in sources:
        with Image.open(source) as image:
            image.save(baseline / source.name)
    print(f"Saved {len(sources)} comparison images from the previous build.")


def main():
    size = inspect_app()
    suite = XML.parse(root / ".build/results.xml").find("testsuite")
    tests = int(suite.get("tests"))
    assert tests > 0 and suite.get("errors") == suite.get("failures") == "0"
    assert len(suite.findall("testcase")) == tests and not suite.findall(".//skipped")
    validate()
    names = [name for _, _, items in chapters for name, _ in items]
    assert sorted(names) == sorted(name for group in groups.values() for name in group)
    lenses = sum(name.startswith("lens-") for name in names)
    frames = {name: {mode: embed(images / f"{name}-{mode}.png") for mode in ("light", "dark")} for name in names}
    before_frames = {}
    before_icon = ""
    if baseline.is_dir():
        for name in comparison:
            for mode in ("light", "dark"):
                path = baseline / f"{name}-{mode}.png"
                if path.is_file():
                    before_frames.setdefault(name, {})[mode] = embed(path)
        icon_path = baseline / "icon_512x512.png"
        if icon_path.is_file():
            before_icon = embed(icon_path)
    today = date.today()
    folder = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else Path.home() / "Downloads" / f"{today}-Sona"
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / "index.html"
    template = Template(Path(__file__).with_suffix(".html").read_text())
    version = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    page = template.substitute(
        date=today.strftime("%d %B %Y"), version=version,
        icon=embed(root / ".build/Sona.iconset/icon_128x128@2x.png"),
        tests=tests, size=f"{size / 1_000_000:.2f}", windows=len(names) - lenses, lenses=lenses,
        count=2 * len(names), chapters=json.dumps(chapters), frames=json.dumps(frames, separators=(",", ":")),
        comparison=json.dumps(list(comparison)), before_frames=json.dumps(before_frames, separators=(",", ":")),
        before_icon=before_icon, has_before=json.dumps(bool(before_frames)))
    target.write_text(page)
    print(f"{size:,} app bytes · {tests} tests · {2*len(names)} renders · arm64 + x86_64 macOS 12.0 · MCP passed")
    print(f"{target} · {target.stat().st_size:,} bytes")


if __name__ == "__main__":
    if sys.argv[1:] == ["--keep-before"]:
        keep_before()
    else:
        main()
