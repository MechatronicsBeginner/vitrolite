#!/bin/bash
# Tools/publish_timetable.sh FILE: puts FILE on the timetable-data branch as timetable.json, if it changed.
# The app downloads it from there, so moving or renaming either one stops updates on every phone. Run by timetable.yml.
set -euo pipefail
BRANCH=timetable-data
export GIT_AUTHOR_NAME="github-actions[bot]" GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
BLOB=$(git hash-object -w "$1")
TREE=$(printf '100644 blob %s\ttimetable.json\n' "$BLOB" | git mktree)
PARENT=()
if [ -n "$(git ls-remote --heads origin $BRANCH)" ]; then
  git fetch -q --depth 1 origin $BRANCH
  [ "$(git rev-parse FETCH_HEAD^{tree})" = "$TREE" ] && { echo "No change"; exit 0; }
  PARENT=(-p "$(git rev-parse FETCH_HEAD)")
fi
git push -q origin "$(git commit-tree "$TREE" ${PARENT[@]+"${PARENT[@]}"} -m "Publish the subway and LRT timetable")":refs/heads/$BRANCH
echo "Published"
