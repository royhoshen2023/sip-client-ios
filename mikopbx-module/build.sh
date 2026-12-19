#!/usr/bin/env bash
# Packages ModuleSipPhonePush as a zip that MikoPBX can install (Modules → Install from file).
set -euo pipefail
cd "$(dirname "$0")"
rm -f ModuleSipPhonePush.zip
chmod +x ModuleSipPhonePush/agi-bin/*.php
(cd ModuleSipPhonePush && zip -qr ../ModuleSipPhonePush.zip . -x '.*' -x '*/.DS_Store')
echo "Created $(pwd)/ModuleSipPhonePush.zip"
