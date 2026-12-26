#!/usr/bin/env python3
"""Collect the licenses of every crate linked into the macOS app.

Usage: python3 tools/licenses.py > THIRD-PARTY-LICENSES.txt
"""
import json, pathlib, subprocess

meta = json.loads(subprocess.check_output(
    ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", "aarch64-apple-darwin"]))
packages = {p["id"]: p for p in meta["packages"]}
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}

# Follow normal dependencies only: build tools are not part of the app.
seen, queue = set(), [i for i, p in packages.items() if p["name"] == "session"]
while queue:
    current = queue.pop()
    if current in seen:
        continue
    seen.add(current)
    queue += [d["pkg"] for d in nodes[current]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]

crates = sorted((packages[i] for i in seen if packages[i]["source"]), key=lambda p: (p["name"], p["version"]))
texts, without = {}, []
print("SESSION includes the following open-source components.\n")
for p in crates:
    print(f"{p['name']} {p['version']}  {p['license'] or 'see license file'}  {p['repository'] or ''}".rstrip())
    root = pathlib.Path(p["manifest_path"]).parent
    found = [f for f in sorted(root.iterdir())
             if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "COPYRIGHT"))]
    for f in found:
        texts.setdefault(f.read_text(errors="replace").strip(), []).append(f"{p['name']} {p['version']}")
    if not found:
        without.append(p)

# Some crates are published without the text of their license.
for p in without:
    if p["repository"] == "https://github.com/madsmtm/objc2":
        # From that repository.
        text = (pathlib.Path(__file__).parent / "objc2-LICENSE-MIT.txt").read_text().strip()
    else:
        # The same as another crate of its repository, or the standard text of the MPL.
        text = next((t for t, users in texts.items() for q in crates if f"{q['name']} {q['version']}" in users
                     and q["license"] == p["license"] and (q["repository"] == p["repository"] or p["license"] == "MPL-2.0")), None)
    if text is None:
        raise SystemExit(f"No license text for {p['name']} {p['version']}")
    texts.setdefault(text, []).append(f"{p['name']} {p['version']}")
print("\nSQLite, compiled into the app, is in the public domain.")
for text, users in texts.items():
    print("\n" + "=" * 79 + "\n" + ", ".join(dict.fromkeys(users)) + "\n" + "-" * 79 + "\n" + text)
