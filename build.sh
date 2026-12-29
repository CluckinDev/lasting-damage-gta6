#!/bin/sh
# Compiles the native module and puts the release archives in dist/.
set -eu
cd "$(dirname "$0")"
${CC:-cc} -shared -fPIC -O2 -s -Wall -Wextra -fvisibility=hidden degats/src/script_pack.c -o degats/libdegats.so -lpthread
rm -rf dist
mkdir -p dist/pengvin
cp -r degats dist/pengvin/
cp README.md LICENSE dist/pengvin/degats/
if [ -d licenses ]; then cp -r licenses dist/pengvin/degats/; fi
(cd dist/pengvin && zip -qrX ../lasting-damage-0.2.10-pengvin.zip degats)
mkdir -p dist/vise/scripts/degats
cp -r degats/scripts/. dist/vise/scripts/
cp README.md LICENSE dist/vise/scripts/degats/
if [ -d licenses ]; then cp -r licenses dist/vise/scripts/degats/; fi
(cd dist/vise && zip -qrX ../lasting-damage-0.2.10-vise-scripts.zip scripts)
rm -rf dist/pengvin dist/vise
