#!/usr/bin/env bash
# Point every Argo CD manifest in this repo at your own copy of it.
# Run once after forking (or after reset-lab.sh, which calls it for you).
#
#   ./scripts/set-repo-url.sh                 # uses the URL of your 'origin' remote
#   ./scripts/set-repo-url.sh https://github.com/<you>/gitops-lab.git
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

new="${1:-$(git remote get-url origin)}"
# git@github.com:user/repo.git -> https://github.com/user/repo.git (Argo CD reads a public repo over https)
new="$(printf '%s' "$new" | sed -E 's#^git@([^:]+):#https://\1/#')"
case "$new" in *.git) ;; *) new="$new.git" ;; esac

old="$(awk '/repoURL:/ {print $2; exit}' bootstrap/root-app.yaml)"
if [ "$old" = "$new" ]; then
  echo "Manifests already point at $new"
  exit 0
fi

files="$(grep -rlF "$old" apps argocd-apps later bootstrap || true)"
for f in $files; do
  OLD="$old" NEW="$new" perl -pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/g' "$f"
  echo "updated $f"
done
echo "Manifests now point at $new. Commit and push before you create any Argo CD app."
