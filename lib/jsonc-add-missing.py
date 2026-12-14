"""Add settings that are missing from a VS Code settings file, keeping everything else as written.

    python3 lib/jsonc-add-missing.py DEFAULTS.json SETTINGS.json

VS Code settings files may hold comments and trailing commas (JSONC), which jq can't read. This adds
each top-level key of DEFAULTS that SETTINGS lacks, just before its closing brace; the user's own
values, comments and layout stay untouched. Prints the added keys, one per line. Exits 2 when
SETTINGS isn't a readable settings object, and then leaves it alone.
"""

import json
import sys


def scan(text):
    """Returns (text with comments and trailing commas blanked out, indices of the other characters
    outside strings and comments). Positions are kept, so indices point into the original text."""
    out = list(text)
    significant = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            significant.append(i)
            i += 1
            while i < n and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
            significant.append(i)
        elif text.startswith("//", i):
            end = text.find("\n", i)
            end = n if end == -1 else end
            out[i:end] = " " * (end - i)
            i = end - 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            end = n if end == -1 else end + 2
            out[i:end] = [ch if ch == "\n" else " " for ch in text[i:end]]
            i = end - 1
        elif not c.isspace():
            if c in "}]" and significant and text[significant[-1]] == ",":
                out[significant[-1]] = " "   # trailing comma: fine for VS Code, not for json
            significant.append(i)
        i += 1
    return "".join(out), significant


def main(defaults_path, settings_path):
    with open(defaults_path, encoding="utf-8") as f:
        defaults = json.load(f)
    with open(settings_path, encoding="utf-8") as f:
        text = f.read()
    clean, significant = scan(text)
    try:
        current = json.loads(clean)
    except ValueError:
        return 2
    if not isinstance(current, dict) or len(significant) < 2 or text[significant[-1]] != "}":
        return 2

    missing = {k: v for k, v in defaults.items() if k not in current}
    if not missing:
        return 0
    close, last = significant[-1], significant[-2]
    entries = ",\n".join(
        "  " + json.dumps(k) + ": " + json.dumps(v, indent=2, ensure_ascii=False).replace("\n", "\n  ")
        for k, v in missing.items()
    )
    comma = "" if text[last] in "{," else ","
    head = text[: last + 1] + comma + text[last + 1 : close]
    head = head.rstrip(" \t")
    if not head.endswith("\n"):
        head += "\n"
    with open(settings_path, "w", encoding="utf-8") as f:
        f.write(head + entries + "\n" + text[close:])
    print("\n".join(missing))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2]))
