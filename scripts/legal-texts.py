#!/usr/bin/env python3
"""Übernimmt Impressum, Datenschutzerklärung und Nutzungsbedingungen von der Website in die App.

    scripts/legal-texts.py           schreibt NotifyAI/Legal/Legal-*.md neu
    scripts/legal-texts.py --check   prüft nur, ob sie zur Website passen (scripts/ci.sh dist)

Quelle ist website/*.html (Deutsch) und website/en/*.html (Englisch). Die App zeigt die Texte unter Einstellungen → Allgemein, auch ohne Internet.
Je Zeile ein Absatz, „## “ ist eine Überschrift, „- “ ein Listenpunkt, innerhalb der Zeile Markdown.
"""

import pathlib
import re
import sys
from html.parser import HTMLParser
from urllib.parse import urljoin

ROOT = pathlib.Path(__file__).resolve().parent.parent
WEBSITE = "https://electricitybird.eu/notifyai/"  # wie in AppLink.swift
PAGES = {
    "impressum": "imprint-de", "datenschutz": "privacyPolicy-de", "nutzungsbedingungen": "terms-de",
    "en/imprint": "imprint-en", "en/privacy": "privacyPolicy-en", "en/terms": "terms-en",
}


class LegalText(HTMLParser):
    BLOCKS = {"h2": "## ", "p": "", "li": "- "}
    INLINE = {"strong": "**"}
    IGNORED = {"ul", "h1", "main"}

    def __init__(self, url):
        super().__init__()
        self.url = url
        self.inside = False
        self.block = None
        self.text = ""
        self.link = ""
        self.lines = []

    def handle_starttag(self, tag, attrs):
        if tag == "main":
            self.inside = True
        elif not self.inside:
            return
        elif tag in self.BLOCKS:
            self.block, self.text = tag, ""
        elif tag == "br":
            self.text += "\n"
        elif tag in self.INLINE:
            self.text += self.INLINE[tag]
        elif tag == "a":
            self.link = urljoin(self.url, dict(attrs)["href"])
            self.text += "["
        elif tag not in self.IGNORED:
            sys.exit(f"✗ <{tag}> kennt scripts/legal-texts.py nicht.")

    def handle_endtag(self, tag):
        if not self.inside:
            return
        if tag == "main":
            self.inside = False
        elif tag == self.block:
            for line in self.text.split("\n"):
                self.lines.append(self.BLOCKS[tag] + line.strip())
            if tag == "p":
                self.lines.append("")
            self.block = None
        elif tag in self.INLINE:
            self.text += self.INLINE[tag]
        elif tag == "a":
            self.text += f"]({self.link})"

    def handle_data(self, data):
        if self.block:
            self.text += re.sub(r"\s+", " ", data)


def convert(page):
    parser = LegalText(f"{WEBSITE}{page}.html")
    parser.feed((ROOT / "website" / f"{page}.html").read_text(encoding="utf-8"))
    return "\n".join(parser.lines).strip() + "\n"


outdated = []
for page, name in PAGES.items():
    target = ROOT / "NotifyAI" / "Legal" / f"Legal-{name}.md"
    text = convert(page)
    if "--check" in sys.argv:
        if not target.exists() or target.read_text(encoding="utf-8") != text:
            outdated.append(target.name)
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(text, encoding="utf-8")
if outdated:
    sys.exit(f"✗ {', '.join(outdated)} passt nicht zur Website – bitte scripts/legal-texts.py ausführen.")
