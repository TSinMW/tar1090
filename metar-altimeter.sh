#!/bin/bash
# Fetch the latest METAR altimeter setting from aviationweather.gov and write it
# where the tar1090 web page can read it (the browser can't fetch the API itself:
# aviationweather.gov sends no CORS header).
#
# Usage: metar-altimeter.sh [STATION] [OUTFILE]
# Run from cron, e.g.:  */30 * * * * /home/linux/tar1090-fork/metar-altimeter.sh KCID
#
# Default OUTFILE is in /var/globe_history, which lighttpd already serves at
# /tar1090/globe_history/ with "Content-Encoding: gzip", so the file is stored gzipped.

set -euo pipefail

STATION="${1:-KCID}"
OUT="${2:-/var/globe_history/altimeter.json}"
URL="https://aviationweather.gov/api/data/metar?ids=${STATION}&format=json"

json=$(curl -sSf --max-time 30 -A "tar1090-altimeter/1.0" "$URL")

result=$(jq -ce --arg st "$STATION" '
    [ .[] | select(.icaoId == $st) ] | first
    | select(. != null and .altim != null)
    | (.rawOb | capture(" A(?<a>[0-9]{4})( |$)")? | .a) as $a
    | {
        station: .icaoId,
        altim_hpa: .altim,
        altim_inhg: (if $a then ($a | tonumber) / 100 else ((.altim / 33.86389) * 100 | round) / 100 end),
        obsTime: .obsTime,
        rawOb: .rawOb,
        fetched: now | floor
      }' <<< "$json") || { echo "$(date -Is) no altimeter in METAR for $STATION" >&2; exit 1; }

tmp="${OUT}.tmp.$$"
printf '%s\n' "$result" | gzip -c > "$tmp"
chmod 644 "$tmp"
mv -f "$tmp" "$OUT"
