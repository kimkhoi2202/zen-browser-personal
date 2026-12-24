#!/usr/bin/env python3
"""Hand the sites you're signed in to in Zen on this Mac over to Zen on your iPhone, once.

Run with no options first: it only counts what it would send and changes nothing.

    scripts/transfer-cookies.py                      # dry run: counts only
    scripts/transfer-cookies.py --device <UDID>      # send to an iPhone on the USB cable
    scripts/transfer-cookies.py --simulator booted   # send to a simulator (for testing)
    scripts/transfer-cookies.py --only github.com,figma.com --device <UDID>

How it stays safe:
- Zen's own cookie database is never opened. The script copies it into a private temporary
  folder and reads the copy, so a running Zen is not disturbed.
- Cookies travel only over the cable (Xcode's device tools), never through any server.
- The temporary file is deleted as soon as it has been copied, and the app deletes its copy
  the moment it has moved the cookies into its browser.
- Container tabs, partitioned (third-party) cookies and expired cookies are left behind, and so
  are Google apps' own per-app sessions (OSID, COMPASS), which would keep Calendar and Drive in
  their desktop layout; the phone mints its own from the Google sign-in, which does travel.
  Session cookies never reach Zen's database, so sites that only use those ask you to sign in.

Some sites (Google, banks) notice a session moving to a new device and sign you out or ask you to
confirm it; that is them protecting you, not something going wrong.
"""

import argparse
import glob
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DESTINATION = "Library/ZenImport/cookies.json"
SAME_SITE = {1: "lax", 2: "strict"}
SECOND_LEVEL = {"co", "com", "org", "net", "ac", "gov", "edu", "ne", "or"}
# A Google app (Calendar, Drive, Docs) keeps its own session on its own host, minted for the
# browser that signed in. Carried to a phone it keeps serving the desktop layout. Left behind,
# the app mints a mobile one from the Google account sign-in, which does travel.
GOOGLE_APP_SESSIONS = {"OSID", "__Secure-OSID", "COMPASS"}


def find_profiles():
    """Zen profiles on this Mac that have cookies, newest first."""
    support = os.path.expanduser("~/Library/Application Support")
    patterns = [
        os.path.join(support, "zen", "Profiles", "*", "cookies.sqlite"),
        os.path.join(support, "Zen*", "*", "cookies.sqlite"),
    ]
    found = {os.path.dirname(path) for pattern in patterns for path in glob.glob(pattern)}
    return sorted(found, key=lambda p: os.path.getmtime(os.path.join(p, "cookies.sqlite")), reverse=True)


def bundle_id():
    value = None
    for name in ("Zen.xcconfig", "Local.xcconfig"):
        path = os.path.join(ROOT, "Config", name)
        if not os.path.exists(path):
            continue
        with open(path) as config:
            for line in config:
                key, _, rest = line.partition("=")
                if key.strip() == "ZEN_BUNDLE_ID":
                    value = rest.split("//")[0].strip()
    return value


def site_of(host):
    """Roughly the registrable domain, for counting: mail.google.com and google.com are one site."""
    labels = host.lstrip(".").split(".")
    if len(labels) >= 3 and len(labels[-1]) == 2 and labels[-2] in SECOND_LEVEL:
        return ".".join(labels[-3:])
    return ".".join(labels[-2:])


def read_cookies(profile, workdir):
    """Reads a private copy of the profile's cookie database."""
    for suffix in ("", "-wal"):
        source = os.path.join(profile, "cookies.sqlite" + suffix)
        if os.path.exists(source):
            shutil.copyfile(source, os.path.join(workdir, "cookies.sqlite" + suffix))
    connection = sqlite3.connect(os.path.join(workdir, "cookies.sqlite"))
    try:
        if connection.execute("pragma quick_check").fetchone()[0] != "ok":
            raise SystemExit("The cookie database was being written while it was copied. Run this again.")
        return connection.execute(
            "select originAttributes, name, value, host, path, expiry, isSecure, isHttpOnly, sameSite"
            " from moz_cookies"
        ).fetchall()
    finally:
        connection.close()


def select(rows, only):
    now = time.time()
    kept, forget = [], []
    skipped = {"container or partitioned": 0, "expired": 0, "not in --only": 0, "Google app session (desktop only)": 0}
    for origin, name, value, host, path, expiry, secure, http_only, same_site in rows:
        if origin:
            skipped["container or partitioned"] += 1
            continue
        # Firefox stores expiry in milliseconds since version 133 and in seconds before that.
        expires = expiry / 1000 if expiry > 100_000_000_000 else float(expiry)
        if expires <= now:
            skipped["expired"] += 1
            continue
        if only and not any(host.lstrip(".") == d or host.endswith("." + d) for d in only):
            skipped["not in --only"] += 1
            continue
        if name in GOOGLE_APP_SESSIONS and not host.startswith(".") and host.endswith(".google.com"):
            skipped["Google app session (desktop only)"] += 1
            # An earlier hand-over may already have put it on the phone.
            forget.append({"domain": host, "name": name})
            continue
        kept.append({
            "name": name, "value": value, "domain": host, "path": path or "/",
            "expires": expires, "secure": bool(secure), "httpOnly": bool(http_only),
            "sameSite": SAME_SITE.get(same_site),
        })
    return kept, skipped, forget


def send_to_device(path, udid, bundle):
    subprocess.run([
        "xcrun", "devicectl", "device", "copy", "to", "--device", udid,
        "--domain-type", "appDataContainer", "--domain-identifier", bundle,
        "--source", path, "--destination", DESTINATION,
    ], check=True, stdout=subprocess.DEVNULL)


def send_to_simulator(path, udid, bundle):
    container = subprocess.run(
        ["xcrun", "simctl", "get_app_container", udid, bundle, "data"],
        check=True, capture_output=True, text=True,
    ).stdout.strip()
    target = os.path.join(container, DESTINATION)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    shutil.copyfile(path, target)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    where = parser.add_mutually_exclusive_group()
    where.add_argument("--device", metavar="UDID", help="send to this iPhone (see: xcrun devicectl list devices)")
    where.add_argument("--simulator", metavar="UDID", help="send to this simulator, or 'booted'")
    parser.add_argument("--profile", help="Zen profile folder (default: the most recently used one)")
    parser.add_argument("--only", help="comma-separated sites to send, e.g. github.com,figma.com")
    parser.add_argument("--bundle-id", default=bundle_id(), help="the iPhone app's bundle ID")
    args = parser.parse_args()

    profiles = [args.profile] if args.profile else find_profiles()
    if not profiles:
        raise SystemExit("No Zen profile with cookies was found. Pass --profile.")
    profile = profiles[0]
    only = [d.strip().lstrip(".").lower() for d in args.only.split(",")] if args.only else []

    workdir = tempfile.mkdtemp(prefix="zen-cookies-")
    os.chmod(workdir, 0o700)
    try:
        cookies, skipped, forget = select(read_cookies(profile, workdir), only)
        sites = len({site_of(c["domain"]) for c in cookies})
        print(f"Profile: {profile}")
        print(f"Would send {len(cookies)} cookie{'s' * (len(cookies) != 1)} for {sites} site{'s' * (sites != 1)}.")
        for reason, count in skipped.items():
            if count:
                print(f"  left behind ({reason}): {count}")
        if not (args.device or args.simulator):
            print("Nothing was sent. Add --device <UDID> to send them to your iPhone.")
            return
        if not cookies:
            raise SystemExit("There is nothing to send.")
        if not args.bundle_id:
            raise SystemExit("Couldn't read the app's bundle ID. Pass --bundle-id.")

        payload = os.path.join(workdir, "cookies.json")
        descriptor = os.open(payload, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, "w") as handle:
            json.dump({"version": 1, "sites": sites, "cookies": cookies, "forget": forget}, handle)
        if args.device:
            send_to_device(payload, args.device, args.bundle_id)
        else:
            send_to_simulator(payload, args.simulator, args.bundle_id)
        print("Sent. Open Zen on the phone (or bring it to the front) to finish; it deletes the file once read.")
    except subprocess.CalledProcessError as error:
        sys.exit(f"Copying to the phone failed ({error}). Is it unlocked and on the cable, with Zen installed from this Mac?")
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


if __name__ == "__main__":
    main()
