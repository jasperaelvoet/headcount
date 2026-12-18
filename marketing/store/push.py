#!/usr/bin/env python3
"""Writes the store text in this folder to App Store Connect. usage: push.py <version>, for example push.py 1.0.1

Creates that version if the app has no version open for editing, then writes every language folder. Submits nothing.
Needs an API client named asc with call(method, path, body) -> (status, json): ../tools/asc.py, or your own in ~/.config/asc.
"""
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.expanduser("~/.config/asc"), os.path.join(HERE, "..", "tools")]
from asc import call

APP = "6846535187"
SITE = "https://jasperaelvoet.github.io/headcount/"
OPEN = ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY")
LIMIT = dict(name=30, subtitle=30, keywords=100, description=4000, promo=170, whats_new=4000)

def must(tag, reply):
    status, body = reply
    print(f"{tag}: {status}", "" if status < 300 else json.dumps(body)[:600], flush=True)
    if status >= 300: sys.exit(1)
    return body

def text(locale, field):
    value = open(os.path.join(HERE, locale, field + ".txt"), encoding="utf-8").read().strip()
    assert len(value) <= LIMIT[field], f"{locale}/{field} is {len(value)} long, limit {LIMIT[field]}"
    return value

want = sys.argv[1]
locales = sorted(d for d in os.listdir(HERE) if os.path.isdir(os.path.join(HERE, d)) and not d.startswith((".", "_")))

versions = must("versions", call("GET", f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=20"))["data"]
editable = [v for v in versions if v["attributes"]["appVersionState"] in OPEN]
if editable:
    version = editable[0]
    if version["attributes"]["versionString"] != want:
        sys.exit(f"version {version['attributes']['versionString']} is open for editing, not {want}")
else:
    version = must("create version", call("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions",
        "attributes": {"platform": "IOS", "versionString": want, "releaseType": "MANUAL"},
        "relationships": {"app": {"data": {"type": "apps", "id": APP}}}}}))["data"]
vid = version["id"]
first = len(versions) == 0 or (len(versions) == 1 and editable)

# Per language, the fields that belong to the version.
have = {l["attributes"]["locale"]: l["id"] for l in
        must("version texts", call("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50"))["data"]}
for loc in locales:
    a = dict(description=text(loc, "description"), keywords=text(loc, "keywords"), promotionalText=text(loc, "promo"),
             marketingUrl=SITE, supportUrl=SITE + "support.html")
    if not first: a["whatsNew"] = text(loc, "whats_new")
    if loc in have:
        must(f"{loc} version text", call("PATCH", f"/v1/appStoreVersionLocalizations/{have[loc]}",
             {"data": {"type": "appStoreVersionLocalizations", "id": have[loc], "attributes": a}}))
    else:
        must(f"{loc} version text (new)", call("POST", "/v1/appStoreVersionLocalizations",
             {"data": {"type": "appStoreVersionLocalizations", "attributes": dict(a, locale=loc),
                       "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}}))

# Per language, name and subtitle. They sit on the app info that is open for editing, not on the one that is live.
infos = must("app infos", call("GET", f"/v1/apps/{APP}/appInfos"))["data"]
info = next((i for i in infos if i["attributes"].get("state") in OPEN or i["attributes"].get("appStoreState") in OPEN), None)
if not info: sys.exit("no app info is open for editing")
have = {l["attributes"]["locale"]: l["id"] for l in
        must("names", call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations?limit=50"))["data"]}
for loc in locales:
    a = dict(name=text(loc, "name"), subtitle=text(loc, "subtitle"), privacyPolicyUrl=SITE + "privacy.html")
    if loc in have:
        must(f"{loc} name", call("PATCH", f"/v1/appInfoLocalizations/{have[loc]}",
             {"data": {"type": "appInfoLocalizations", "id": have[loc], "attributes": a}}))
    else:
        must(f"{loc} name (new)", call("POST", "/v1/appInfoLocalizations",
             {"data": {"type": "appInfoLocalizations", "attributes": dict(a, locale=loc),
                       "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}}))
print("version", want, vid, "is written; nothing was submitted")
