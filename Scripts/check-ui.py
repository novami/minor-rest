#!/usr/bin/env python3
"""Kontrola vzhledu: fonty jen z AppFonts (ne .headline, .caption …) a odsazení jen z Metrics (ne čísla v .padding a spacing)."""
import glob
import re
import sys

ALLOWED = "Features/Shared/Support/AppFonts.swift"
bad = re.compile(
    r"\.font\(\s*(?:\.(?:largeTitle|title[23]?|headline|subheadline|body|callout|footnote|caption2?)\b|\.system\()"
)
pad = re.compile(r"\.padding\((?:[^()]*,\s*)?[1-9]\d*\)|spacing: [1-9]\d*[,)]")
errors = []
for f in glob.glob("**/*.swift", recursive=True):
    if f == ALLOWED or not f.startswith(("App/", "Features/")):
        continue
    for no, line in enumerate(open(f, encoding="utf-8"), 1):
        code = line.split("//")[0]
        if bad.search(code):
            errors.append(f"{f}:{no}: error: písmo jen přes AppFonts (fonts.ui/small/heading/title/code, AppFonts.icon)")
        if pad.search(code):
            errors.append(f"{f}:{no}: error: odsazení jen přes Metrics (xxs/xs/sm/md/lg/xl/xxl)")

print("\n".join(errors))
sys.exit(1 if errors else 0)
