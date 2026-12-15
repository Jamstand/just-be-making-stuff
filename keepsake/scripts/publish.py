#!/usr/bin/env python3
"""Uploads a built IPA to the Keepsake server and updates version.json + the AltStore-style source.
Usage: publish.py <server> <ipa> <icon.png> <build> <version> <notes>   (needs env OIDC_TOKEN)"""
import json, os, sys, urllib.request, datetime

server, ipa, icon, build, version, notes = sys.argv[1:7]
token = os.environ["OIDC_TOKEN"]
UA = {"User-Agent": "keepsake-publisher/1.0"}  # Cloudflare blocks Python's default user agent (error 1010)
build = int(build)

def put(name, data, ctype):
    req = urllib.request.Request(f"{server}/app/{name}", data=data, method="PUT",
                                 headers={**UA, "Authorization": f"Bearer {token}", "Content-Type": ctype})
    with urllib.request.urlopen(req) as r:
        print(name, r.status)

def get_json(name):
    try:
        with urllib.request.urlopen(urllib.request.Request(f"{server}/app/{name}", headers=UA)) as r:
            return json.load(r)
    except Exception:
        return None

data = open(ipa, "rb").read()
date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
ipa_name = f"Keepsake-{build}.ipa"
ipa_url = f"{server}/app/{ipa_name}"

put(ipa_name, data, "application/octet-stream")
put("Keepsake.ipa", data, "application/octet-stream")
put("icon.png", open(icon, "rb").read(), "image/png")

entry = {"version": version, "buildVersion": str(build), "date": date, "downloadURL": ipa_url,
         "size": len(data), "localizedDescription": notes, "minOSVersion": "16.0"}
old = get_json("source.json")
versions = [entry] + [v for v in (old or {}).get("apps", [{}])[0].get("versions", []) if v.get("buildVersion") != str(build)]
source = {
    "name": "Keepsake",
    "identifier": "com.keepsake.source",
    "sourceURL": f"{server}/app/source.json",
    "iconURL": f"{server}/app/icon.png",
    "apps": [{
        "name": "Keepsake",
        "bundleIdentifier": "com.keepsake.app",
        "developerName": "Keepsake",
        "subtitle": "Encrypted photo & video vault",
        "localizedDescription": "Your photos and videos, end-to-end encrypted in your own cloud.",
        "iconURL": f"{server}/app/icon.png",
        "tintColor": "7A3CFF",
        "version": version, "versionDate": date, "versionDescription": notes,
        "downloadURL": ipa_url, "size": len(data),
        "versions": versions[:20],
    }],
    "news": [],
}
put("source.json", json.dumps(source, indent=2).encode(), "application/json")
put("version.json", json.dumps({"version": version, "build": build, "url": ipa_url, "notes": notes, "date": date}).encode(), "application/json")
