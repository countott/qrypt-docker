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
    mkdir -p -m 700 /root/.qrypt
    mkdir -p /tmp/remote /tmp/view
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
wait_mounted() {
  for _ in {1..60}; do
    [[ $(docker inspect --format '{{.State.Running}}' "$cid") == true ]] || return 1
    if docker exec "$cid" sh -c 'grep -q " /tmp/view .* - fuse.qrypt " /proc/self/mountinfo'; then
      return 0
    fi
    sleep 0.5
  done
  echo "qrypt mount timed out" >&2
  return 1
}
wait_mounted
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

# Reuse only this private fixture. Pause its Core while PID 1 continues polling.
# Wait for log events instead of assuming the scheduler runs at exact intervals.
wait_log() {
  for _ in {1..60}; do
    if docker logs "$cid" 2>&1 | grep -F -- "$1" >/dev/null; then return 0; fi
    [[ $(docker inspect --format '{{.State.Running}}' "$cid") == true ]] || break
    sleep 0.5
  done
  echo "Missing event: $1" >&2
  return 1
}
docker start "$cid" >/dev/null
wait_mounted
core=$(docker exec "$cid" sh -ec '
  for proc in /proc/[0-9]*; do
    case "$(tr "\000" " " < "$proc/cmdline" 2>/dev/null)" in
      */qrypt\ core\ serve\ *) echo "${proc##*/}" ;;
    esac
  done
')
[[ $core =~ ^[0-9]+$ && $core -gt 1 ]]
docker exec "$cid" kill -STOP "$core"
wait_log 'Mount status timed out (2/3)'
docker exec "$cid" kill -CONT "$core"
wait_log 'Mount status recovered after 2 timeout(s)'
test "$(timeout 10 docker exec --user 99:100 "$cid" cat /tmp/view/sample.bin)" = check-seek-ok
echo 'Recovered from two timeouts with the original mount'

docker exec "$cid" kill -STOP "$core"
wait_log 'Mount status timed out (3/3)'
docker exec "$cid" kill -CONT "$core"
test "$(timeout 45 docker wait "$cid")" = 1
test "$(docker logs "$cid" 2>&1 | grep -Fc 'Mount status timed out (1/3)')" = 2
test "$(docker logs "$cid" 2>&1 | grep -Fc 'Mount status timed out (2/3)')" = 2
echo 'Successful poll reset the counter. Three consecutive timeouts ended the mount.'
