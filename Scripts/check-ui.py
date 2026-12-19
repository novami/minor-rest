#!/usr/bin/env python3
"""Kontrola písma: fonty jen z AppFonts, ne systémové styly (.headline, .caption …) ani pevné velikosti."""
import glob
import re
import sys

ALLOWED = "Features/Shared/Support/AppFonts.swift"
bad = re.compile(
    r"\.font\(\s*(?:\.(?:largeTitle|title[23]?|headline|subheadline|body|callout|footnote|caption2?)\b|\.system\()"
)
errors = []
for f in glob.glob("**/*.swift", recursive=True):
    if f == ALLOWED or not f.startswith(("App/", "Features/")):
        continue
    for no, line in enumerate(open(f, encoding="utf-8"), 1):
        if bad.search(line.split("//")[0]):
            errors.append(f"{f}:{no}: error: písmo jen přes AppFonts (fonts.ui/small/heading/title/code, AppFonts.icon)")

print("\n".join(errors))
sys.exit(1 if errors else 0)
