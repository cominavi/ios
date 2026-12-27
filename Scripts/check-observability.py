"""Refresh the static route registry and analytics contract with --write."""
from pathlib import Path
import json
import re
import sys

root = Path(__file__).resolve().parents[1]
app = root / "ComiNavi"
errors = []

def checked(file, body):
    if "--write" in sys.argv:
        file.write_text(body)
    elif not file.exists() or file.read_text() != body:
        errors.append(f"{file}: run python3 Scripts/check-observability.py --write")

paths = json.loads((root / "Packages/CominaviAPIClient/Sources/CominaviAPIClient/openapi.json").read_text())["paths"]
lines = []
for path, operations in sorted(paths.items(), key=lambda item: (item[0].count("{"), item[0])):
    for verb, route in sorted(operations.items()):
        name = route["operationId"]
        assert re.fullmatch(r"[a-zA-Z0-9_]+", name)
        assert re.fullmatch(r"[/a-zA-Z0-9_{}-]+", path)
        lines.append(f'        ("{verb.upper()}", "{path}", "{name}"),')
checked(app / "DiagnosticRoutes.swift", """// Generated from the bundled OpenAPI contract by Scripts/check-observability.py.
extension DiagnosticRoute {
    static let all = [
""" + "\n".join(lines) + """
    ].map { DiagnosticRoute(method: $0.0, path: $0.1, operation: $0.2) }
}
""")

telemetry = (app / "Telemetry.swift").read_text()
def names(name):
    source = (app / "AppTrack.swift").read_text() if name == "UserIntent" else telemetry
    body = source.split("enum " + name + ":", 1)[1].split("{", 1)[1]
    values = []
    for line in body.strip().splitlines():
        if not line.strip(): continue
        if not line.strip().startswith("case "):
            break
        for item in line.strip()[5:].split(","):
            values.append(item.split("=")[-1].strip(' "'))
    assert len(values) == len(set(values)) and len(values) >= 10
    return sorted(values)
contract = dict(schema_version=2, owner="iOS", deprecated=[], screens=names("ProductScreen"),
                intents=names("UserIntent"), outcomes=names("ResultCode"), integer_fields=names("ObservationField"),
                results=[name+".finished" for name in names("Work")])
checked(root / "docs/telemetry.json", json.dumps(contract, indent=2, sort_keys=True) + "\n")
for file in app.rglob("*.swift"):
    text = file.read_text()
    if file.name not in ("ComiNaviApp.swift", "Telemetry.swift", "AppTrack.swift") and "PostHogSDK." in text:
        errors.append(f"{file}: route product events through AppTrack or Telemetry")
    if re.search(r"AppTrack\.userIntent\([^)]*\"(?:plan_id|public_circle_id|memo|query|token)\"", text):
        errors.append(f"{file}: remove sensitive intent field")
if "captureScreenViews = false" not in (app / "ComiNaviApp.swift").read_text():
    errors.append("Disable automatic screen capture before adding explicit screens")
if errors:
    sys.exit("\n".join(errors))
