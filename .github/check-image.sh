#!/usr/bin/env bash
# Checks that the image given as the argument scans a library it can't write to.
set -euo pipefail

image=$1
api=http://127.0.0.1:7296
work=$(mktemp -d)
# Shows the log when a check fails.
trap 'docker logs bayun || true; docker rm --force --volumes bayun >/dev/null || true; rm -r "$work"' EXIT

mkdir -p "$work/library/Senvar"
echo page >"$work/1.jpg"
python3 -m zipfile -c "$work/library/Senvar/Senvar 01.cbz" "$work/1.jpg"
echo damaged >"$work/library/Senvar/Senvar 02.cbz"
# The server isn't root, and mktemp lets in only the owner.
chmod -R a+rX "$work"

docker run --detach --name bayun --read-only --publish 127.0.0.1:7296:7296 \
  --env TZ=Europe/Warsaw --volume /data --volume "$work/library:/library:ro" "$image"
curl --silent --show-error --fail --retry 10 --retry-delay 1 --retry-all-errors "$api/health"

password=$(head -c 16 /dev/urandom | base64)
echo "$password" | docker exec --interactive bayun bayun admin create tavi
token=$(jq --null-input --arg password "$password" '{login: "tavi", $password, device_name: "check"}' |
  curl --silent --show-error --fail --json @- "$api/api/v1/tokens" | jq --raw-output .token)
call() {
  curl --silent --show-error --fail --header "Authorization: Bearer $token" "$@"
}

call "$api/api/v1/admin/server" | jq --exit-status '.time_zone == "Europe/Warsaw"'
call --json '{"name": "Comics", "root_path": "/library", "default_kind": "comic"}' \
  "$api/api/v1/admin/libraries"
for _ in {1..30}; do
  job=$(call "$api/api/v1/admin/jobs?state=finished" | jq '.items[0]')
  [[ $job == null ]] || break
  sleep 1
done
# One file is read and the damaged one is listed.
jq --exit-status '.result | .error == null and .files_added >= 1 and .needs_attention == 1' <<<"$job"

docker stop bayun
[[ $(docker inspect --format '{{.State.ExitCode}}' bayun) == 0 ]]
