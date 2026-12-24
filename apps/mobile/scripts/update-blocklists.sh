#!/bin/sh
# Rebuilds the ad, tracker and cookie-banner rules the app ships with.
#
# Downloads the public lists, converts them to WebKit's content-blocker format with AdGuard's
# SafariConverterLib, and writes them with a manifest into Zen/Resources/Blocklists.
# Run it before a release to ship fresh rules; the app compiles them on its first launch.
#
# Needs: git, swift (Xcode), curl, python3.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$root/build/blocklists"
out="$root/Zen/Resources/Blocklists"
converter_version="v4.3.2"

mkdir -p "$work/lists" "$out"

if [ ! -x "$work/SafariConverterLib/.build/release/ConverterTool" ]; then
  rm -rf "$work/SafariConverterLib"
  git clone --quiet --depth 1 --branch "$converter_version" \
    https://github.com/AdguardTeam/SafariConverterLib "$work/SafariConverterLib"
  (cd "$work/SafariConverterLib" && swift build -c release --product ConverterTool)
fi
converter="$work/SafariConverterLib/.build/release/ConverterTool"

fetch() {
  curl --fail --silent --show-error --location --max-time 120 "$2" -o "$work/lists/$1"
}
fetch easylist.txt    https://easylist.to/easylist/easylist.txt
fetch mobile-ads.txt  https://filters.adtidy.org/ios/filters/11_optimized.txt
fetch easyprivacy.txt https://easylist.to/easylist/easyprivacy.txt
fetch cookies.txt     https://secure.fanboy.co.nz/fanboy-cookiemonster.txt

cat "$work/lists/easylist.txt" "$work/lists/mobile-ads.txt" > "$work/lists/ads.txt"
cp "$work/lists/easyprivacy.txt" "$work/lists/privacy.txt"

for list in ads privacy cookies; do
  "$converter" convert --safari-version 26.0 \
    --input-path "$work/lists/$list.txt" \
    --safari-rules-json-path "$out/$list.json" \
    --advanced-blocking-rules-path /dev/null >/dev/null
done

# WebKit refuses a list of more than 150,000 rules, so the manifest records each count.
python3 - "$out" <<'PY'
import datetime, json, pathlib, sys

out = pathlib.Path(sys.argv[1])
now = datetime.datetime.now(datetime.timezone.utc)
rules = {name: len(json.loads((out / f"{name}.json").read_text())) for name in ("ads", "privacy", "cookies")}
too_long = {name: count for name, count in rules.items() if count > 150000}
if too_long:
    sys.exit(f"over WebKit's 150,000-rule limit: {too_long}")
manifest = {
    # Changing the version makes the app compile the lists again.
    "version": now.strftime("%Y%m%d%H%M"),
    # Shown in Settings, so it is the date where the lists were built, not the date in UTC.
    "builtAt": f"{now.astimezone().day} {now.astimezone().strftime('%B %Y')}",
    "rules": rules,
}
(out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(manifest)
PY
