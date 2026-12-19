#!/usr/bin/env bash
# Boundaries. Every import of one of this package's targets, or of a product
# it depends on, is declared in the manifest by the target that makes it. The
# manifest's dependency lists are the arrows between the eight boxes, so an
# undeclared import is an arrow nobody agreed to.
#
# The build checks this too (`--explicit-target-dependency-import-check
# error`), but only for a module it compiles: an incremental build that has
# nothing to recompile passes a tree it refused a moment before. This reads
# every file every time, sources and tests alike, so the answer does not
# depend on what is in .build.
#
# Exits non-zero and names every undeclared import.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

manifest="$(mktemp)"
trap 'rm -f "$manifest"' EXIT
swift package dump-package >"$manifest" || exit 1

python3 -I - "$manifest" <<'PY'
import json, os, re, sys

package = json.load(open(sys.argv[1]))
targets = {target["name"]: target for target in package["targets"]}

def declared(target):
    names = set()
    for dependency in target["dependencies"]:
        for kind in ("byName", "target", "product"):
            if kind in dependency:
                names.add(dependency[kind][0])
    return names

products = {
    dependency["product"][0]
    for target in targets.values()
    for dependency in target["dependencies"]
    if "product" in dependency
}
known = set(targets) | products

pattern = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+"
    r"(?:(?:struct|class|enum|protocol|typealias|func|var|let|actor)\s+)?"
    r"([A-Za-z_][A-Za-z0-9_]*)"
)

bad = False
for name, target in sorted(targets.items()):
    root = target.get("path") or ("Tests/" if target["type"] == "test" else "Sources/") + name
    excluded = [os.path.join(root, entry) for entry in target.get("exclude", [])]
    allowed = declared(target)
    for folder, subfolders, files in os.walk(root):
        subfolders[:] = [s for s in subfolders if os.path.join(folder, s) not in excluded]
        for file in sorted(files):
            if not file.endswith(".swift"):
                continue
            path = os.path.join(folder, file)
            for number, line in enumerate(open(path, encoding="utf-8"), 1):
                match = pattern.match(line)
                if not match:
                    continue
                module = match.group(1)
                if module in known and module != name and module not in allowed:
                    print(f"{path}:{number}: {name} imports {module}, which it does not declare")
                    bad = True

sys.exit(1 if bad else 0)
PY
