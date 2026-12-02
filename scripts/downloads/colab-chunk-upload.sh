#!/usr/bin/env bash
# Generic Archive.org download to Google Drive in fixed-size chunks on Colab
set -euo pipefail
URL="${1:?Archive.org direct URL required}"
DEST="${2:?Drive destination directory required}"
CHUNK="${3:-100000000}"
mkdir -p /content/chunk-work "$DEST"
aria2c -c -x16 -s16 --file-allocation=none -o /content/chunk-work/source "$URL"
split -b "$CHUNK" -d -a 3 /content/chunk-work/source "$DEST/.part_"
i=1
for f in "$DEST"/.part_*; do
  mv "$f" "$DEST/part$(printf '%03d' "$i").rar"
  i=$((i+1))
done
rm -f /content/chunk-work/source
echo DONE
