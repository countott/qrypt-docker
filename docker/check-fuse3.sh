#!/usr/bin/env bash
# Test only a private, offline localfs fixture. No host directories or 115 credentials.
set -euo pipefail
image=${1:?Usage: bash docker/check-fuse3.sh IMAGE}
test -c /dev/fuse
name=qrypt-check-$$
cid=$(docker run --name "$name" -d --network none --cap-add SYS_ADMIN \
  --device /dev/fuse --entrypoint /bin/sh "$image" -ec '
    umask 000
    command -v fusermount3 >/dev/null
    mkdir -m 700 /root/.qrypt
    mkdir /tmp/remote /tmp/view
    printf check-seek-ok > /tmp/remote/sample.bin
    cat > /root/.qrypt/qrypt.toml <<EOF
version = "1"
[mount]
mount_point = "/tmp/view"
allow_other = true
[mount.options]
linux = ["uid=99", "gid=100", "umask=000", "noexec"]
[[mounts]]
name = "fixture"
type = "localfs"
[mounts.params]
root_path = "/tmp/remote"
EOF
    exec /usr/local/bin/qrypt mount fixture --stop-core
  ')
cleanup() {
  if [[ $? != 0 ]]; then docker logs "$cid" || true; fi
  docker rm -f "$cid" >/dev/null
}
trap cleanup EXIT
for _ in {1..60}; do
  if docker exec "$cid" sh -c 'grep -q " /tmp/view .* - fuse.qrypt " /proc/self/mountinfo'; then
    break
  fi
  sleep 0.5
done
for id in 0:0 99:100; do
  docker exec --user "$id" "$cid" sh -ec '
    cd /tmp/view
    test "$(stat -c %u:%g:%a .)" = 99:100:777
    test "$(stat -c %u:%g:%a sample.bin)" = 99:100:777
    test "$(dd if=sample.bin bs=1 skip=6 2>/dev/null)" = seek-ok
  '
done
docker stop --time 65 "$cid" >/dev/null
test "$(docker inspect --format '{{.State.ExitCode}}' "$cid")" = 0
