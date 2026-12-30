#!/usr/bin/env bash
# The sandbox has twice reset this branch back to its base commit while the
# remote kept the real history, leaving local commits stranded on `beda73c`.
# Pushing then fails with "fetch first", and the tempting answer — force-push —
# would throw away the remote's commits.
#
# This repairs it the honest way: keep the local work as a patch, move the
# branch to the remote's commit, re-apply, commit again. No history is rewritten
# anywhere.
#
#   tools/repair_branch.sh            # repair if needed, do nothing otherwise
#   tools/repair_branch.sh --dry-run  # just report
set -euo pipefail

dry=0
[ "${1:-}" = "--dry-run" ] && dry=1

branch=$(git rev-parse --abbrev-ref HEAD)
git fetch -q origin "$branch"
ahead=$(git rev-list --count "origin/$branch..$branch")
behind=$(git rev-list --count "$branch..origin/$branch")
echo "branch $branch: $ahead ahead, $behind behind origin"

if [ "$ahead" -eq 0 ] || [ "$behind" -eq 0 ]; then
    echo "nothing to repair (fast-forward or clean)"
    exit 0
fi
if [ "$(git status --porcelain | wc -l)" -ne 0 ]; then
    echo "working tree is dirty — commit or stash first" >&2
    exit 1
fi

patch=$(mktemp)
message=$(mktemp)
git log -1 --format=%B > "$message"
git diff "origin/$branch" "$branch" > "$patch"
echo "local work saved: $(wc -l < "$patch") lines"

if [ "$dry" -eq 1 ]; then
    echo "dry run: would reset to origin/$branch and re-apply the patch"
    exit 0
fi

git reset --hard "origin/$branch" >/dev/null
git apply --3way "$patch"
git add -A
git commit -q -F "$message"
echo "repaired: $(git log --oneline -1)"
