#!/usr/bin/env bash
# Checksum verification shared by release.yml and publish.yml. Run it after the
# release assets are downloaded and before anything is uploaded to an index.
#
# Usage:
#   verify-dist-checksums.sh <dist-dir>
#
# Fails unless:
#   1. <dist-dir> contains SHA256SUMS
#   2. every file SHA256SUMS lists is present and its checksum matches
#   3. the wheels and sdists present are exactly the files SHA256SUMS lists,
#      so a file added to the Release later is not uploaded
#
# On success SHA256SUMS is removed, because everything left in <dist-dir> is
# uploaded to the index.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <dist-dir>" >&2
  exit 2
fi
cd "$1"

[ -f SHA256SUMS ] || { echo "::error::the release has no SHA256SUMS"; exit 1; }
sha256sum --check --strict SHA256SUMS

listed="$(awk '{print $2}' SHA256SUMS | sed 's/^\*//' | sort)"
present="$(printf '%s\n' *.whl *.tar.gz | sort)"
if [ "$listed" != "$present" ]; then
  echo "::error::release assets do not match SHA256SUMS"
  diff <(echo "$listed") <(echo "$present") || true
  exit 1
fi

rm SHA256SUMS
