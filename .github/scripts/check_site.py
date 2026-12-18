#!/usr/bin/env python3
"""Fails when a page of the site points at a local file that is not there. usage: check_site.py <site folder>"""
import os, re, sys
from html.parser import HTMLParser

root = sys.argv[1]
BASE = "/headcount/"  # where GitHub Pages serves the site
missing = []

class Refs(HTMLParser):
    def __init__(self): super().__init__(); self.refs = []
    def handle_starttag(self, tag, attrs):
        for k, v in attrs:
            if k in ("href", "src") and v: self.refs.append(v)
            if k == "srcset" and v: self.refs += [p.split()[0] for p in v.split(",")]

pages = [f for f in os.listdir(root) if f.endswith(".html")]
for page in pages:
    p = Refs(); p.feed(open(os.path.join(root, page), encoding="utf-8").read())
    for ref in p.refs:
        if re.match(r"^(https?:|mailto:|#|data:)", ref): continue
        path = ref.split("#")[0].split("?")[0]
        path = path[len(BASE):] if path.startswith(BASE) else path.lstrip("./")
        target = os.path.join(root, path or "index.html")
        if os.path.isdir(target): target = os.path.join(target, "index.html")
        if not os.path.exists(target): missing.append(f"{page}: {ref}")
print(f"{len(pages)} pages checked")
if missing:
    print("missing:\n  " + "\n  ".join(missing)); sys.exit(1)
