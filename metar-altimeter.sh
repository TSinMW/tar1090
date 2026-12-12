#!/bin/bash
# Fetch the latest METAR altimeter setting from aviationweather.gov and write it
# where the tar1090 web page can read it (the browser can't fetch the API itself:
# aviationweather.gov sends no CORS header).
#
# Usage: metar-altimeter.sh STATION [OUTFILE]
#   STATION  any METAR station: 4-letter ICAO (KCID, KORD, EGLL, CYYZ ...), any case.
#            A 3-letter US identifier (CID, ORD) is turned into its K-code.
# Run from cron, e.g.:  28,58 * * * * /home/linux/tar1090-fork/metar-altimeter.sh KCID
#
# Default OUTFILE is in /var/globe_history, which lighttpd already serves at
# /tar1090/globe_history/ with "Content-Encoding: gzip", so the file is stored gzipped.

set -euo pipefail

if [[ $# -lt 1 || -z "$1" ]]; then
    echo "usage: $0 STATION [OUTFILE]   (e.g. $0 KCID)" >&2
    exit 2
fi
STATION="${1^^}"
if [[ ! "$STATION" =~ ^[A-Z0-9]{3,4}$ ]]; then
    echo "$(date -Is) invalid station '$1' (expected e.g. KCID or CID)" >&2
    exit 2
fi
[[ ${#STATION} -eq 3 ]] && STATION="K$STATION"
OUT="${2:-/var/globe_history/altimeter.json}"
URL="https://aviationweather.gov/api/data/metar?ids=${STATION}&format=json"

json=$(curl -sSf --max-time 30 -A "tar1090-altimeter/1.0" "$URL")

result=$(jq -ce --arg st "$STATION" '
    [ .[] | select(.icaoId == $st) ] | first
    | select(. != null and .altim != null)
    | ([.rawOb | capture(" A(?<a>[0-9]{4})( |$)")? | .a] | first) as $a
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
