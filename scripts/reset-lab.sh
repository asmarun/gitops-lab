#!/usr/bin/env bash
# Put the lab files back to their starting state for a new practice run.
# Your history stays: this stages a normal commit on top of it (nothing is rewritten).
#
#   ./scripts/reset-lab.sh
#
# The starting state is whatever the tag 'lab-start' points at.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

start_tag="${START_TAG:-lab-start}"
paths="apps argocd-apps later bootstrap"   # docs/ and scripts/ are never changed by the exercises

if ! git rev-parse -q --verify "refs/tags/$start_tag" >/dev/null; then
  echo "Tag '$start_tag' not found. Fetch it first: git fetch --tags" >&2
  exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "You have uncommitted changes. Commit or stash them first." >&2
  exit 1
fi

# shellcheck disable=SC2086
git rm -r -q --ignore-unmatch -- $paths
# shellcheck disable=SC2086
git checkout "$start_tag" -- $paths
./scripts/set-repo-url.sh >/dev/null
# shellcheck disable=SC2086
git add -A -- $paths

cat <<MSG
Lab files are back at '$start_tag' (staged, not committed).

Next:
  git status                                   # review
  git commit -m "reset: start practice run N"
  git push

Then start on a fresh cluster, so nothing from the last run is left behind:
  kind delete cluster --name lab
  kind create cluster --name lab
Optional: mark the run you just finished first, e.g.  git tag -a practice-run-N -m "..." HEAD~1
MSG
