#!/usr/bin/env bash
# Copy the scripts and docs each skill needs from the numbered sections of Trident-Protect
# into the skill folders, so every skill is self-contained and can be packaged.
#
# Usage:  ./sync.sh           copy everything
#         ./sync.sh -h        show this help
#
# The numbered sections (00-prerequisites ... 07-replication, lib) are the source of
# truth. The copies inside the skill folders are generated: never edit them, edit the
# source and run this script again. The same goes for skills/_shared, which is copied
# to <skill>/references/, and for the script-templates of the repository, which go to
# trident-protect-hooks/script-templates.
#
# The folder layout inside a skill mirrors Trident-Protect, so the scripts find
# lib/tp-common.sh with the same relative path (../../lib) as in the repository.
set -euo pipefail

case "${1:-}" in
  "") ;;
  -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "ERROR: unknown option $1" >&2; exit 1 ;;
esac

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$(cd "$here/.." && pwd)"
SKILLS="trident-protect-setup trident-protect-backup trident-protect-restore trident-protect-hooks trident-protect-replication"

# copy_item <skill> <path relative to Trident-Protect>: bring the copy inside the skill folder up to date.
copy_item() {
  local skill=$1 rel=$2
  case "$skill" in ""|*/*|*..*) echo "ERROR: bad skill name '$skill'" >&2; exit 1 ;; esac
  case "$rel" in ""|/*|*..*) echo "ERROR: bad path '$rel'" >&2; exit 1 ;; esac
  [ -e "$src/$rel" ] || { echo "ERROR: $rel does not exist in Trident-Protect" >&2; exit 1; }
  [ -d "$here/$skill" ] || { echo "ERROR: skill folder $skill does not exist" >&2; exit 1; }
  mkdir -p "$(dirname "$here/$skill/$rel")"
  # Update in place instead of deleting and recreating: cloud-synced folders (OneDrive)
  # turn a quick delete-and-copy into "... 2" conflict copies.
  if [ -d "$src/$rel" ]; then
    mkdir -p "$here/$skill/$rel"
    rsync -a --delete --exclude .DS_Store "$src/$rel/" "$here/$skill/$rel/"
  else
    cmp -s "$src/$rel" "$here/$skill/$rel" 2>/dev/null || cp -p "$src/$rel" "$here/$skill/$rel"
  fi
}

# Items every skill needs: shared helpers and the environment check.
common_items() {
  copy_item "$1" lib
  copy_item "$1" 00-prerequisites
}

sync_skill() {
  local skill=$1
  common_items "$skill"
  case "$skill" in
    trident-protect-setup)
      copy_item "$skill" 01-appvaults
      copy_item "$skill" 02-applications
      ;;
    trident-protect-backup)
      copy_item "$skill" 04-schedules
      copy_item "$skill" 06-execution-hooks/scripts/hook-results.sh
      ;;
    trident-protect-restore)
      copy_item "$skill" 05-restore
      copy_item "$skill" 06-execution-hooks/scripts/hook-results.sh
      ;;
    trident-protect-hooks)
      copy_item "$skill" 06-execution-hooks
      # Script templates live at the repository root, next to Trident-Protect.
      if [ -d "$src/../script-templates" ]; then
        mkdir -p "$here/$skill/script-templates"
        rsync -a --delete --exclude .DS_Store "$src/../script-templates/" "$here/$skill/script-templates/"
      else
        echo "WARNING: ../script-templates not found, hooks skill has no templates" >&2
      fi
      ;;
    trident-protect-replication)
      copy_item "$skill" 07-replication
      ;;
    *) echo "ERROR: unknown skill $skill" >&2; exit 1 ;;
  esac

  # Shared references (generated copies).
  mkdir -p "$here/$skill/references"
  cp -p "$here/_shared/conventions.md" "$here/$skill/references/conventions.md"
  cp -p "$here/_shared/tested-status.md" "$here/$skill/references/tested-status.md"
  cp -p "$here/_shared/crd-cheatsheet.md" "$here/$skill/references/crd-cheatsheet.md"
  cp -p "$here/_shared/cli-reference.md" "$here/$skill/references/cli-reference.md"

  find "$here/$skill" -name .DS_Store -delete 2>/dev/null || true
}

for skill in $SKILLS; do
  sync_skill "$skill"
  scripts=$(find "$here/$skill" -name '*.sh' | wc -l | tr -d ' ')
  files=$(find "$here/$skill" -type f | wc -l | tr -d ' ')
  echo "$skill: $files files ($scripts scripts)"
done
