#!/bin/bash
# Re-pins every image in docker-compose.yml to the newest digest of its tag.
#
# Images are pinned as  repo:tag@sha256:...  so deployments are reproducible
# and `docker compose pull` never picks up an unreviewed image. Run this to
# fetch security patches, review `git diff`, commit, then run
# ~/update_shipyard.sh to deploy.
set -euo pipefail
cd "$(dirname "$0")"

COMPOSE=docker-compose.yml

grep -oE '^\s*image:\s*\S+' "$COMPOSE" | awk '{print $2}' | sort -u | while read -r ref; do
    tagged="${ref%@*}"            # strip any existing @sha256:...
    repo="${tagged%:*}"
    echo "==> $tagged"
    docker pull -q "$tagged" >/dev/null
    digest=$(docker image inspect "$tagged" --format '{{join .RepoDigests "\n"}}' \
        | grep -F "$repo@" | head -1 | cut -d@ -f2 || true)
    if [ -z "$digest" ]; then
        echo "    could not resolve a digest, leaving as is" >&2
        continue
    fi
    new="$tagged@$digest"
    if [ "$ref" != "$new" ]; then
        # Escape regex metacharacters (dots, brackets, the | delimiter, ...)
        # so the old ref is matched literally, not as a pattern.
        ref_re=$(printf '%s' "$ref" | sed 's/[][\.*^$|/]/\\&/g')
        sed -i "s|image: ${ref_re}\$|image: ${new}|" "$COMPOSE"
        echo "    updated -> $digest"
    else
        echo "    unchanged"
    fi
done

echo
git --no-pager diff --stat -- "$COMPOSE" || true
