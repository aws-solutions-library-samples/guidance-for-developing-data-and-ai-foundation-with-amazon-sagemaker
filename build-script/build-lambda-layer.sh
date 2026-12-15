#!/usr/bin/env bash

# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.

# This script builds a Lambda layer zip for the Python 3.13 x86_64 runtime from
# a pinned requirements file. It skips the build when the zip already matches
# the requirements file, which it tracks with a stamp file next to the zip.
# Example usage:
# ./build-script/build-lambda-layer.sh <requirements-file> <build-dir>
#
# Writes <build-dir>.zip, with the packages under python/ as Lambda expects.
# Only prebuilt Linux wheels are installed (--only-binary=:all:), so the layer
# works on Lambda whatever OS builds it, and no package build scripts run.

set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <requirements-file> <build-dir>" >&2
    exit 1
fi

req="$1"
dir="$2"
zip="$dir.zip"
stamp="$dir.requirements.md5"

sum=$(python3 -c 'import hashlib, sys; print(hashlib.md5(open(sys.argv[1], "rb").read()).hexdigest())' "$req")

if [[ -f "$zip" && "$(cat "$stamp" 2>/dev/null)" == "$sum" ]]; then
    echo "Lambda layer $zip is up to date"
    exit 0
fi

echo "Building Lambda layer $zip"
rm -rf "$dir" "$zip" "$stamp"
mkdir -p "$dir/python"
pip3 install -q -r "$req" -t "$dir/python" \
    --platform manylinux2014_x86_64 --python-version 3.13 --only-binary=:all:
(cd "$dir" && python3 -m zipfile -c "../$(basename "$zip")" python)
echo "$sum" > "$stamp"
