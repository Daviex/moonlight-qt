"""Check the Qt editor against the player settings table, including enum spellings.

Run with the path to the compiled settings-table helper as the only argument.
"""
import json
from pathlib import Path
import re
import subprocess
import sys

dialog = Path(__file__).resolve().parents[2] / "app/gui/SteamFrameSettingsDialog.qml"
table = subprocess.check_output(sys.argv[1:], text=True)
native = {row[0]: row[1:] for row in (line.split() for line in table.splitlines())}
rows = re.findall(r'^\s*(toggle|choice|number)\("([^"]+)", qsTr\("[^"]+"\),\s*([^,\)]+)([^\n]*(?:\n\s*\[[^\n]+)?)',
                  dialog.read_text(encoding="utf8"), re.M)
assert len(rows) >= 40, "Unexpected editor format"
# Qt-only launch arguments are deliberately absent from the player's INI.
launcher = {
    "launcher/gaze_roi": ("false", None),
    "launcher/mic_opus": ("false", None),
    "launcher/preset": ('"balanced"', ["fast", "balanced", "quality"]),
    "launcher/pacing": ('"preset"', ["preset", "latency", "balanced", "smoothness"]),
    "launcher/match_fps": ("false", None),
    "launcher/link_rates": ("false", None),
    "launcher/pause_wifi_scans": ("false", None),
}
for kind, path, default, rest in rows:
    if path.startswith("launcher/"):
        initial, values = launcher.pop(path)
        assert default == initial, (path, default, initial)
        if values is not None:
            if path == "launcher/pacing" and "pacingValues" in rest:
                rest = re.search(r'property var pacingValues:\s*(\[[^\]]+\])', dialog.read_text(encoding="utf8"))[1]
            assert kind == "choice" and json.loads(re.search(r'\[[^\]]+\]', rest)[0]) == values, path
        else:
            assert kind == "toggle", path
        continue
    minimum, maximum, initial, *names = native[path]
    assert json.loads(default) == json.loads(initial), (path, default, initial)
    if kind == "choice":
        options = json.loads(re.search(r'\[[^\]]+\]', rest)[0])
        if names:
            assert set(options) <= set(names), (path, options, names)
        else:
            assert all(int(minimum) <= v <= int(maximum) for v in options), path
    elif kind == "number":
        low, high = map(int, rest.split(",")[1:3])
        assert int(minimum) <= low < high <= int(maximum), (path, low, high, minimum, maximum)
assert not launcher, launcher
print(f"Verified {len(rows)} Qt settings against player descriptors and launcher options")
