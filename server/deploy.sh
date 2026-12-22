#!/bin/bash
# Copy the project to a computer over SSH, build, run the tests in the image, then (re)start the hub.
# Usage: server/deploy.sh [ssh-host]   (default: $EYEPATCH_SSH or "my-server")
# The computer's own server/.env and the volume are never touched.
set -euo pipefail
cd "$(dirname "$0")/.."
HOST="${1:-${EYEPATCH_SSH:-my-server}}"
DIR="${EYEPATCH_DIR:-Desktop/eyepatch}"
rsync -az --delete --exclude .git --exclude '.venv*' --exclude __pycache__ --exclude '*.egg-info' --exclude .pytest_cache \
  --exclude .DS_Store --exclude server/.env --exclude /eyepatch/lib/ --exclude /android/ --exclude /macos/ --exclude /brand/ \
  --exclude /docs/ --exclude /data/ ./ "$HOST:$DIR/"
ssh "$HOST" bash -s -- "$DIR" <<'REMOTE'
set -euo pipefail
cd ~/"$1/server"
if [ ! -f .env ]; then  # first time: listen on the VPN address if there is one, and only on this computer if not
  ip=$(tailscale ip -4 2>/dev/null | head -1 || true)
  { echo "EYEPATCH_HOST=${ip:-127.0.0.1}"; echo "EYEPATCH_NAME=$(hostname -s)"; echo "VIDEO_GID=$(getent group video | cut -d: -f3)"; } > .env
  echo "Wrote server/.env (listening on ${ip:-127.0.0.1})."
fi
value() { sed -n "s/^$1=//p" .env | tail -1 | tr -d "\"' "; }
HOST_IP=$(value EYEPATCH_HOST); PORT=$(value EYEPATCH_PORT)
case "$HOST_IP" in ''|0.0.0.0) HOST_IP=127.0.0.1;; esac
PORT="${PORT:-8970}"

export BUILDX_NO_DEFAULT_ATTESTATIONS=1
docker compose build -q
log=/tmp/eyepatch-tests.log
if ! docker run --rm --init --network none --entrypoint python eyepatch-hub -m pytest -q -p no:cacheprovider tests > "$log" 2>&1; then
  tail -30 "$log"; echo "The tests failed, so nothing was restarted. See $log on the server."; exit 1
fi
tail -1 "$log"
docker compose up -d 2>&1 | tail -2
want=$(docker image inspect -f '{{.Id}}' eyepatch-hub)
got=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.image"}}' eyepatch-hub-1)
[ "$want" = "$got" ] || { echo "The running container isn't the new build."; exit 1; }
for _ in $(seq 1 30); do
  h=$(curl -fsS -m 3 "http://$HOST_IP:$PORT/api/v1/health" 2>/dev/null || true)
  case "$h" in *eyepatch*) echo "$h"; exit 0;; esac
  sleep 1
done
echo "Eyepatch isn't answering on $HOST_IP:$PORT (got: $h). See: docker logs eyepatch-hub-1"; exit 1
REMOTE
