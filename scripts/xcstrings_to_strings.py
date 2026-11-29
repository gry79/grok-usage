#!/usr/bin/env python3
"""Turn the English String Catalog into a .strings file for the ad-hoc app bundle.

Xcode compiles Localizable.xcstrings itself. build.sh uses this so the menu
bar app can look strings up without an Xcode build.
"""

import json
import sys
from pathlib import Path


def escape(value: str) -> str:
    return (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
    )


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: xcstrings_to_strings.py Localizable.xcstrings Localizable.strings", file=sys.stderr)
        return 2
    catalog = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    language = catalog.get("sourceLanguage", "en")
    lines = [
        "/* Generated from Localizable.xcstrings. Edit the catalog, then rebuild. */",
        "",
    ]
    for key, entry in catalog.get("strings", {}).items():
        localizations = entry.get("localizations", {})
        unit = localizations.get(language, {}).get("stringUnit", {})
        value = unit.get("value", key)
        comment = entry.get("comment")
        if comment:
            lines.append(f"/* {comment.replace('*/', '* /')} */")
        lines.append(f'"{escape(key)}" = "{escape(value)}";')
        lines.append("")
    Path(sys.argv[2]).write_text("\n".join(lines), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
