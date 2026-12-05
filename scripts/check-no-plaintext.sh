#!/usr/bin/env bash
# Pre-commit check: staged files under secrets/ must carry SOPS metadata.
# It is a guard against mistakes, not proof that every value is encrypted.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

status=0
while IFS= read -r -d '' file; do
    # The dummy example is the one intentionally unencrypted file.
    [[ $file == secrets/prod.example.yaml ]] && continue
    # Check the staged content, not the working copy. No grep -q: exiting early
    # can break the pipe and fail under pipefail.
    if ! git show ":$file" | grep '^sops:' >/dev/null; then
        printf 'refusing to commit %s: no SOPS metadata (sops: key)\n' "$file" >&2
        status=1
    fi
done < <(git diff --cached --name-only -z --no-renames --diff-filter=d -- secrets/)

exit "$status"
