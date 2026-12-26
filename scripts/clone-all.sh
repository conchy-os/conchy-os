#!/usr/bin/env bash
set -euo pipefail
# По умолчанию размещаем репозитории рядом с conchy-os.
cd -- "${CONCHY_WORKSPACE:-$(dirname -- "$0")/../..}"
repos=$(gh api --hostname github.com --paginate 'orgs/conchy-os/repos?type=all&per_page=100' --jq '.[].full_name')
[[ -n $repos ]] || { echo "GitHub вернул пустой список" >&2; exit 1; }
failed=0
while IFS= read -r repo; do
  [[ $repo =~ ^conchy-os/[A-Za-z0-9_.-]+$ ]] || exit 1
  dir=${repo#*/}
  if [[ $dir == conchy-cast && ! -e $dir/.git ]]; then dir=conchy-cast-repo; fi
  if [[ -e $dir || -L $dir ]]; then
    echo "Уже существует, пропускаю $dir"
    continue
  fi
  gh repo clone "github.com/$repo" "./$dir" </dev/null || failed=1
done <<< "$repos"
exit "$failed"
