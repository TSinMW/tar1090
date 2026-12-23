#!/bin/bash
# Poll runway visual range (RVR) for an airport from swim.vncrcc.org and keep a rolling
# history where the tar1090 web page can read and plot it (the API sends no CORS header,
# so the browser can't fetch it itself).
#
# Usage: rvr-poll.sh AIRPORT [OUTFILE] [HOURS]
#   AIRPORT  ICAO code, any case (KCID). A 3-letter US identifier (CID) gets a K prefix.
#   HOURS    how much history to keep (default 24)
# Run from cron every 3 minutes, e.g.:
#   */3 * * * * /home/linux/tar1090-fork/rvr-poll.sh KCID >> /home/linux/rvr-poll.log 2>&1
#
# Default OUTFILE is in /var/globe_history, which lighttpd already serves at
# /tar1090/globe_history/ with "Content-Encoding: gzip", so the file is stored gzipped.

set -euo pipefail

if [[ $# -lt 1 || -z "$1" ]]; then
    echo "usage: $0 AIRPORT [OUTFILE] [HOURS]   (e.g. $0 KCID)" >&2
    exit 2
fi
APT="${1^^}"
if [[ ! "$APT" =~ ^[A-Z0-9]{3,4}$ ]]; then
    echo "$(date -Is) invalid airport '$1' (expected e.g. KCID or CID)" >&2
    exit 2
fi
[[ ${#APT} -eq 3 ]] && APT="K$APT"
OUT="${2:-/var/globe_history/rvr.json}"
HOURS="${3:-24}"
URL="https://swim.vncrcc.org/api/rvr/${APT,,}"

json=$(curl -sSf --max-time 30 -A "tar1090-rvr/1.0" "$URL")

old='{}'
if [[ -s "$OUT" ]]; then
    old=$(gzip -dc "$OUT" 2>/dev/null || cat "$OUT") || old='{}'
    jq -e . >/dev/null 2>&1 <<< "$old" || old='{}'
fi

result=$(jq -ce --arg apt "$APT" --argjson keep "$((HOURS * 3600))" --argjson old "$old" '
    select(.runways | type == "array")
    | (now | floor) as $now
    | {
        t: $now,
        link: .link,
        rwy: ( [ .runways[] | select(.runway != null) | {
                  key: (.runway | tostring),
                  value: {
                      td: .touchdownFt, tdTr: .touchdownTrend, tdC: .touchdownCode,
                      mid: .midpointFt, midTr: .midpointTrend, midC: .midpointCode,
                      ro: .rolloutFt, roTr: .rolloutTrend, roC: .rolloutCode,
                      edge: .edgeLights, cl: .centerlineLights,
                      age: .ageSec, stale: .stale
                  } } ] | from_entries )
      } as $s
    | {
        airport: $apt,
        updated: $now,
        samples: ( [ (if $old.airport == $apt then ($old.samples // []) else [] end)[]
                     | select(.t > $now - $keep) ] + [$s] )
      }' <<< "$json") || { echo "$(date -Is) bad RVR response for $APT" >&2; exit 1; }

tmp="${OUT}.tmp.$$"
printf '%s\n' "$result" | gzip -c > "$tmp"
chmod 644 "$tmp"
mv -f "$tmp" "$OUT"
