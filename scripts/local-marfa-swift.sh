#!/usr/bin/env bash
# Builds this worktree's app against a local marfa-swift checkout instead of the pinned release, and puts the pin
# back. Use it while a change to marfa-swift (or to the Marfa core under it) is not released yet.
#
#   scripts/local-marfa-swift.sh <marfa-swift checkout>  # build against that checkout
#   scripts/local-marfa-swift.sh --undo                  # build against the pinned release again
#
# The script writes Memos.xcworkspace, which holds Memos.xcodeproj and the checkout, and Xcode then uses the checkout
# wherever the project asks for marfa-swift. SwiftPM names a local package after its folder, so the checkout is linked
# in as .local/marfa-swift. Git ignores the workspace, which holds its own Package.resolved, and the link, so no
# committed file changes. The override applies only to a build through the workspace (scripts/build_and_run.sh does
# that while the workspace exists); the project on its own still resolves the pinned release.
# scripts/check-local-marfa-swift.sh fails while the override is on.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
workspace="${root}/Memos.xcworkspace"
local_dir="${root}/.local"
link="${local_dir}/marfa-swift"

fail() {
  echo "local-marfa-swift.sh: $1" >&2
  exit 1
}

usage() {
  fail "usage: scripts/local-marfa-swift.sh <marfa-swift checkout> | --undo"
}

reopen_note() {
  if pgrep -x Xcode >/dev/null 2>&1; then
    echo "Xcode is running. Close any window that has Memos open and open it again, so it reads the change. The script does not close Xcode."
  fi
}

undo() {
  if [[ ! -e "${workspace}" && ! -L "${link}" ]]; then
    return 0
  fi
  rm -rf "${workspace}"
  rm -f "${link}"
  rmdir "${local_dir}" 2>/dev/null || true
  echo "Back on the pinned marfa-swift."
  reopen_note
}

case "${1:-}" in
  --undo)
    [[ $# -eq 1 ]] || usage
    undo
    exit 0
    ;;
  "" | -*) usage ;;
esac
[[ $# -eq 1 ]] || usage

checkout="$(cd "$1" 2>/dev/null && pwd -P)" || fail "$1 is not a folder."
if [[ ! -f "${checkout}/Package.swift" || ! -f "${checkout}/core.pin" || ! -f "${checkout}/scripts/core.sh" ]] ||
  ! grep -qF '.binaryTarget(name: "MarfaCoreFFI"' "${checkout}/Package.swift"; then
  fail "${checkout} is not a marfa-swift checkout (no Package.swift with MarfaCoreFFI, core.pin and scripts/core.sh)."
fi
if [[ ! -d "${checkout}/Frameworks/MarfaCoreFFI.xcframework" ]]; then
  fail "${checkout} has no Frameworks/MarfaCoreFFI.xcframework yet. Run scripts/core.sh there first, or, to build against a Marfa checkout that is not released, MARFA_CORE_LOCAL=<marfa checkout> scripts/core.sh."
fi
[[ "${checkout}" != "${root}" ]] || fail "${checkout} is this app, not marfa-swift."
if [[ -e "${workspace}" && ! -L "${link}" ]]; then
  fail "${workspace} exists and this script did not make it. Remove it, or keep it and do not use this script."
fi

mkdir -p "${local_dir}"
ln -sfn "${checkout}" "${link}"
mkdir -p "${workspace}"
cat >"${workspace}/contents.xcworkspacedata" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "group:Memos.xcodeproj">
   </FileRef>
   <FileRef
      location = "group:.local/marfa-swift">
   </FileRef>
</Workspace>
XML

echo "Building against ${checkout}."
echo "Build with -workspace Memos.xcworkspace. Run scripts/local-marfa-swift.sh --undo before a pull request."
reopen_note
