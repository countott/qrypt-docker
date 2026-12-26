#!/usr/bin/env bash
# Test only a private, offline localfs fixture. No host directories or 115 credentials.
set -euo pipefail
image=${1:?Usage: bash docker/check-fuse3.sh IMAGE}
test -c /dev/fuse
name=qrypt-check-$$
# The default Docker AppArmor profile denies mount on GitHub's Ubuntu VMs.
# Use a job-local profile permitting only the disposable fixture target.
security=()
profile=
cid=
cleanup() {
  local rc=$?
  if [[ -n $cid ]]; then
    if (( rc != 0 )); then docker logs "$cid" || true; fi
    docker rm -f "$cid" >/dev/null || true
  fi
  if [[ -n $profile ]]; then
    if (( rc != 0 )); then
      sudo journalctl -k --no-pager -g "profile=\"$name\"" -n 8 || true
    fi
    sudo apparmor_parser -R "$profile" || true
    rm -f "$profile"
  fi
}
trap cleanup EXIT
if [[ ${RUNNER_ENVIRONMENT:-} == github-hosted && ${GITHUB_REPOSITORY:-} == countott/qrypt-docker ]] &&
    [[ $(docker info --format '{{json .SecurityOptions}}') == *apparmor* ]]; then
  profile=$(mktemp "$RUNNER_TEMP/qrypt-apparmor-XXXXXX")
  cat >"$profile" <<PROFILE
profile $name flags=(attach_disconnected,mediate_deleted) {
  file,
  network,
  capability,
  signal,
  ptrace (read,readby) peer=$name,
  mount -> /tmp/view/,
  umount /tmp/view/,
  deny /sys/** wklx,
  deny /proc/sys/** wklx,
  deny /proc/{kcore,sysrq-trigger} rwklx,
}
PROFILE
  sudo apparmor_parser -a "$profile"
  security+=(--security-opt "apparmor=$name")
fi
cid=$(docker run --name "$name" "${security[@]}" -d --network none --cap-add SYS_ADMIN \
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
mounted=false
for _ in {1..60}; do
  [[ $(docker inspect --format '{{.State.Running}}' "$cid") == true ]] || exit 1
  if docker exec "$cid" sh -c 'grep -q " /tmp/view .* - fuse.qrypt " /proc/self/mountinfo'; then
    mounted=true
    break
  fi
  sleep 0.5
done
[[ $mounted == true ]] || { echo "qrypt mount timed out" >&2; exit 1; }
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
