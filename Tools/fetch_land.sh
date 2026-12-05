#!/bin/bash
# fetch_land.sh - downloads the Natural Earth 1:50m land polygons (public domain)
# into ./Resources. Run once; Build_app.sh also calls it when the file is missing.
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p Resources
OUT="Resources/ne_50m_land.geojson"
URL="https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_50m_land.geojson"

if [ -f "$OUT" ]; then
  echo "Already present: $OUT"
  exit 0
fi

echo "Downloading Natural Earth land (1:50m)"
curl -fL --retry 2 --connect-timeout 15 -o "$OUT.part" "$URL"
mv "$OUT.part" "$OUT"
echo "Saved: $OUT"