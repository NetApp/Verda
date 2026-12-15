#!/usr/bin/env bash
# Build the .skill packages (zip files) for the five Trident Protect skills.
#
# Usage:  ./package.sh                 sync, check and package into ../../skill-packages
#         ./package.sh -o DIR          write the packages into DIR
#         ./package.sh --no-sync       skip sync.sh (use the skill folders as they are)
#         ./package.sh -h              show this help
#
# Steps: run sync.sh (copies scripts and docs into the skill folders), check every
# skill (SKILL.md with a matching name, no duplicate "... 2" files that cloud-synced
# folders such as OneDrive can create, bash syntax of all scripts, scripts executable),
# then zip each skill folder to <DIR>/<skill>.skill. Existing packages of the same name
# are replaced. The default folder is outside the repository (next to Trident-Protect).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="$here/../../skill-packages"
do_sync=true
skills=(trident-protect-setup trident-protect-backup trident-protect-restore trident-protect-hooks trident-protect-replication)

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -o|--output)
      { [ $# -ge 2 ] && [ -n "$2" ]; } || { echo "ERROR: $1 needs a folder" >&2; exit 1; }
      out="$2"; shift 2 ;;
    --no-sync) do_sync=false; shift ;;
    *) echo "ERROR: unknown option $1" >&2; exit 1 ;;
  esac
done

command -v rsync >/dev/null || { echo "ERROR: rsync is not installed" >&2; exit 1; }
command -v zip >/dev/null || { echo "ERROR: zip is not installed" >&2; exit 1; }

if $do_sync; then
  "$here/sync.sh"
  sleep 3   # let cloud-synced folders settle before checking for duplicates
fi

# Check one skill folder; prints problems and returns 1 if there are any.
check_skill() {
  local skill=$1 dir="$here/$1" bad=0 name f
  [ -f "$dir/SKILL.md" ] || { echo "ERROR: $skill/SKILL.md is missing" >&2; return 1; }
  name=$(sed -n '2,/^---$/{s/^name: *//p;}' "$dir/SKILL.md" | head -1)
  [ "$name" = "$skill" ] || { echo "ERROR: $skill/SKILL.md has name '$name', expected '$skill'" >&2; bad=1; }
  grep -q '^description: ' "$dir/SKILL.md" || { echo "ERROR: $skill/SKILL.md has no description" >&2; bad=1; }
  while IFS= read -r f; do
    echo "ERROR: duplicate file or folder (cloud sync conflict?): ${f#"$here"/}" >&2; bad=1
  done < <(find "$dir" -name '* 2*' -prune -print)
  while IFS= read -r f; do
    bash -n "$f" || { echo "ERROR: syntax error in ${f#"$here"/}" >&2; bad=1; }
    [ -x "$f" ] || { echo "ERROR: not executable: ${f#"$here"/} (chmod +x the source script and sync again)" >&2; bad=1; }
  done < <(find "$dir" -path '*/scripts/*.sh')
  return $bad
}

failed=false
for skill in "${skills[@]}"; do check_skill "$skill" || failed=true; done
if $failed; then
  echo "Nothing packaged. Delete the duplicates (rm -rf the paths listed above), fix the errors and run again." >&2
  exit 1
fi

mkdir -p "$out"
out="$(cd "$out" && pwd)"
for skill in "${skills[@]}"; do
  # Zip in a temporary folder and copy: zip replaces its output file by rename, which
  # fails inside cloud-synced folders such as OneDrive.
  tmpzip="$(mktemp -d)/$skill.skill"
  (cd "$here" && zip -qr "$tmpzip" "$skill" -x '*.DS_Store')
  cp "$tmpzip" "$out/$skill.skill"
  rm -rf "$(dirname "$tmpzip")"
  echo "$out/$skill.skill ($(unzip -Z1 "$out/$skill.skill" | grep -vc '/$') files)"
done
