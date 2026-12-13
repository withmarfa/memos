#!/usr/bin/env bash
# Fails while scripts/local-marfa-swift.sh has the app building against a local marfa-swift, and when either of its
# git-ignored files is tracked, so the override never reaches a pull request.
#
#   scripts/check-local-marfa-swift.sh
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ -e Memos.xcworkspace || -L .local/marfa-swift ]] || [[ -n "$(git ls-files -- Memos.xcworkspace .local)" ]]; then
  echo "check-local-marfa-swift.sh: the app builds against a local marfa-swift. Run scripts/local-marfa-swift.sh --undo before you push." >&2
  exit 1
fi
