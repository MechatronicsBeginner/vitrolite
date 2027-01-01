#!/bin/bash
# Tools/publish_live_lines.sh FILE: puts FILE on the live-lines branch as live-lines.json, if it changed.
# The app reads it from there, so never move, rename or delete either one. Run by live-lines.yml.
set -euo pipefail
BRANCH=live-lines
export GIT_AUTHOR_NAME="github-actions[bot]" GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
TREE=$(printf '100644 blob %s\tlive-lines.json\n' "$(git hash-object -w "$1")" | git mktree)
PARENT=()
if [ -n "$(git ls-remote --heads origin $BRANCH)" ]; then
  git fetch -q --depth 1 origin $BRANCH
  [ "$(git rev-parse FETCH_HEAD^{tree})" = "$TREE" ] && { echo "No change"; exit 0; }
  PARENT=(-p "$(git rev-parse FETCH_HEAD)")
fi
git push -q origin "$(git commit-tree "$TREE" ${PARENT[@]+"${PARENT[@]}"} -m "Live times: $(cat "$1")")":refs/heads/$BRANCH
echo "Published"
