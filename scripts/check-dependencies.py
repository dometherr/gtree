#!/usr/bin/env python3
"""Check pinned Gtree dependencies against OSV and verify the vendored files."""

import hashlib
import json
from pathlib import Path
import subprocess
import sys
from urllib.parse import urlsplit


def dependencies(root):
    lockfile = root / "Package.resolved"
    pins = json.loads(lockfile.read_text())["pins"]
    if not pins:
        raise ValueError("No Swift packages found in Package.resolved")

    for pin in pins:
        location = urlsplit(pin["location"])
        if location.scheme != "https" or not location.hostname or location.username:
            raise ValueError(f"Review non-public Swift package location: {pin['identity']}")
        name = (location.hostname + location.path).removesuffix(".git").lower()
        state = pin["state"]
        yield f"{name}@{state['version']}", {
            "package": {"ecosystem": "SwiftURL", "name": name},
            "version": state["version"],
        }
        yield f"{name} revision", {"commit": state["revision"]}

    vendor = root / "Sources/GtreeApp/Markdown/Renderer/vendor"
    packages = json.loads((vendor / "dependencies.json").read_text())["packages"]
    if not packages or {p["file"] for p in packages} != {p.name for p in vendor.glob("*.js")}:
        raise ValueError("The renderer dependency inventory does not match the bundled JavaScript files")

    for package in packages:
        content = (vendor / package["file"]).read_bytes()
        if hashlib.sha256(content).hexdigest() != package["sha256"]:
            raise ValueError(f"Bundled renderer integrity mismatch: {package['file']}")
        yield f"{package['name']}@{package['version']}", {
            "package": {"ecosystem": "npm", "name": package["name"]},
            "version": package["version"],
        }


def main(root, report_path):
    items = list(dependencies(root))
    request = json.dumps({"queries": [query for _, query in items]})
    raw = subprocess.run(
        ["curl", "--fail", "--silent", "--show-error", "--max-time", "60",
         "--proto", "=https", "--header", "Content-Type: application/json",
         "--data-binary", "@-", "https://api.osv.dev/v1/querybatch"],
        input=request, text=True, capture_output=True, check=True,
    )
    results = json.loads(raw.stdout)["results"]
    if len(results) != len(items):
        raise ValueError("Incomplete OSV response")

    report_path.write_text(json.dumps({"queries": [query for _, query in items],
                                      "results": results}, indent=2) + "\n")
    findings = False
    for (label, _), result in zip(items, results):
        if result.get("next_page_token"):
            raise ValueError(f"OSV returned an incomplete advisory list for {label}")
        advisories = [vulnerability["id"] for vulnerability in result.get("vulns", [])]
        print(f"{label}: {', '.join(advisories) if advisories else 'no known advisories'}")
        findings |= bool(advisories)
    return int(findings)


if __name__ == "__main__":
    try:
        sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2])))
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError) as error:
        print(f"Dependency scan incomplete: {error}", file=sys.stderr)
        sys.exit(2)
