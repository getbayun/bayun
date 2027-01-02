#!/usr/bin/env bash
# Checks that the image given as the argument scans a library it can't write to.
set -euo pipefail

image=$1
api=http://127.0.0.1:7296
work=$(mktemp -d)
# Shows the log when a check fails.
trap 'docker logs bayun || true; docker rm --force --volumes bayun >/dev/null || true; rm -r "$work"' EXIT

mkdir -p "$work/library/Senvar"
# One red pixel.
base64 --decode >"$work/1.png" <<<iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGM4wcAAAAJcAMlDyBJGAAAAAElFTkSuQmCC
python3 -m zipfile -c "$work/library/Senvar/Senvar 01.cbz" "$work/1.png"
echo damaged >"$work/library/Senvar/Senvar 02.cbz"
# The server isn't root, and mktemp lets in only the owner.
chmod -R a+rX "$work"

docker run --detach --name bayun --read-only --publish 127.0.0.1:7296:7296 \
  --env TZ=Europe/Warsaw --volume /data --volume /cache --volume "$work/library:/library:ro" "$image"
curl --silent --show-error --fail --retry 10 --retry-delay 1 --retry-all-errors "$api/health"

# The web app comes from the same address, compressed. Not through `grep --quiet`, which stops at
# the first match, and then curl fails when it still has something to write.
[[ $(curl --silent --show-error --fail --header 'Accept: text/html' "$api/settings") == *flutter_bootstrap.js* ]]
[[ $(curl --silent --show-error --fail --header 'Accept-Encoding: gzip' --output /dev/null \
  --write-out '%header{content-encoding}' "$api/main.dart.js") == gzip ]]

# The fonts for other scripts come with their license.
[[ $(curl --silent --show-error --fail "$api/fonts/OFL.txt") == *Noto* ]]
mapfile -t fonts < <(docker export bayun | tar --list | grep '^web/fonts/.*\.woff2$')
[[ ${#fonts[@]} -gt 700 ]]
curl --silent --show-error --fail --output /dev/null "$api/${fonts[0]#web/}"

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
  job=$(call "$api/api/v1/admin/jobs?state=finished" | jq 'first(.items[] | select(.kind == "scan")) // null')
  [[ $job == null ]] || break
  sleep 1
done
# One file is read and the damaged one is listed.
jq --exit-status '.result | .error == null and .files_added >= 1 and .needs_attention == 1' <<<"$job"

profile=$(call "$api/api/v1/profiles" | jq --raw-output '.items[0].id')
library=$(call "$api/api/v1/admin/libraries" | jq "{library_ids: [.items[0].id]}")
account=$(call "$api/api/v1/account" | jq --raw-output .id)
call --request PATCH --json "$library" "$api/api/v1/admin/accounts/$account"
call --request PATCH --json "$library" "$api/api/v1/profiles/$profile"
for _ in {1..30}; do
  cover=$(call --header "X-Profile-Id: $profile" "$api/api/v1/series" | jq --raw-output '.items[0].cover.small')
  [[ $cover == null ]] || break
  sleep 1
done
call --header "X-Profile-Id: $profile" --output "$work/cover.jpg" "$api$cover"
[[ $(file --brief --mime-type "$work/cover.jpg") == image/jpeg ]]

docker stop bayun
[[ $(docker inspect --format '{{.State.ExitCode}}' bayun) == 0 ]]
