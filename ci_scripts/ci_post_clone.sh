#!/bin/sh
# Xcode Cloud runs this right after cloning. The Xcode project isn't committed
# (it is generated from project.yml), so generate it here.
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH"

# Signing team: set DEVELOPMENT_TEAM as an environment variable in the Xcode Cloud workflow.
if [ -n "$DEVELOPMENT_TEAM" ]; then
  echo "DEVELOPMENT_TEAM = $DEVELOPMENT_TEAM" > Config/Local.xcconfig
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi
xcodegen generate
