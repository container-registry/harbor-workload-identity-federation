#!/usr/bin/env python3
"""Regenerate the Kroki SVGBob image links in every tracked Markdown file.

A diagram lives in an HTML comment, and the image link Kroki renders follows it:

    <!--
    ```SVGBob
    <ascii diagram>
    ```
    -->
    ![alt](https://kroki.io/svgbob/svg/<encoded>)

The link is added when it is missing. Every '-->' in the diagram body is
rewritten to '-–>' (EN DASH in the middle): a literal '-->' would close the
comment early on GitHub and leak the diagram, and SVGBob draws both the same.

With --check, nothing is written and the exit code is 1 if a link is stale.
"""

import base64
import re
import subprocess
import sys
import zlib

DASH = "-–>"
OPENER = re.compile(r"<!--\s*```SVGBob\n")

BLOCK = re.compile(
    r"(<!--\s*```SVGBob\n)"
    r"((?:(?!\n```).)*?)"
    r"(\n```(?:(?!-->).)*?-->)"
    r"(?:(\s*!\[[^\]]*\]\(https://kroki\.io/svgbob/svg/)[A-Za-z0-9_=-]*\))?",
    re.DOTALL,
)


def encode(diagram: str) -> str:
    return base64.urlsafe_b64encode(zlib.compress(diagram.encode(), 9)).decode()


def render(match: re.Match) -> str:
    body = match.group(2).replace("-->", DASH)
    link = match.group(4) or "\n![Diagram](https://kroki.io/svgbob/svg/"
    return match.group(1) + body + match.group(3) + link + encode(body) + ")"


def main() -> int:
    check = "--check" in sys.argv[1:]
    root = subprocess.check_output(["git", "rev-parse", "--show-toplevel"], text=True).strip()
    listed = subprocess.check_output(["git", "-C", root, "ls-files", "-z", "*.md"], text=True)
    stale, unparsed = [], []
    for rel in filter(None, listed.split("\0")):
        path = f"{root}/{rel}"
        try:
            with open(path, encoding="utf-8") as f:
                original = f.read()
        except (UnicodeDecodeError, FileNotFoundError):
            continue
        updated, matched = BLOCK.subn(render, original)
        # A block the pattern cannot parse would otherwise be skipped and pass the check.
        if matched != len(OPENER.findall(original)):
            unparsed.append(rel)
            continue
        if updated == original:
            continue
        stale.append(rel)
        if not check:
            with open(path, "w", encoding="utf-8") as f:
                f.write(updated)
    for rel in stale:
        print(f"{'stale' if check else 'updated'}: {rel}")
    for rel in unparsed:
        print(f"unparsed SVGBob block, expected <!-- ```SVGBob ... ``` ... -->: {rel}", file=sys.stderr)
    if check and stale:
        print("run: task svgbob", file=sys.stderr)
    return 1 if unparsed or (check and stale) else 0


if __name__ == "__main__":
    sys.exit(main())
