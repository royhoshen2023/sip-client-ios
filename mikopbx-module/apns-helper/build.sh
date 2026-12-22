#!/usr/bin/env bash
# Builds the static apns-send helpers into the module (x86_64 and ARM64 MikoPBX).
set -euo pipefail
cd "$(dirname "$0")"
for arch in amd64 arm64; do
  CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -ldflags="-s -w" \
    -o ../ModuleSipPhonePush/bin/apns-send-$arch .
done
ls -l ../ModuleSipPhonePush/bin/apns-send-*
