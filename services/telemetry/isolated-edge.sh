#!/bin/bash
# Keep the edge in its own network namespace. Install egress rules before running tailscaled.
set -euo pipefail
umask 077
name=tagwerk-edge
runtime=/run/tagwerk-edge
state=/var/lib/tagwerk-edge
proxy=/run/tagwerk-pilot/socket
image=nginx@sha256:83cc137be6094da4a311e2882a048eb15d463ff06250f4c05dd611d27468bdce
export DOCKER_HOST=unix:///var/run/docker.sock
test "$(id -u)" = 0
case "${1:-}" in
stop)
    if docker inspect "$name" >/dev/null 2>&1; then
        test "$(docker inspect -f '{{index .Config.Labels "tagwerk.edge"}}' "$name")" = isolated-v1
        docker stop -t 15 "$name" >/dev/null
        # Auto-removal may still own the container name after stop returns.
        for ((attempt=0;attempt<100;attempt++)); do
            remaining=$(docker ps -aq --filter "name=^/${name}$")
            if test -z "$remaining"; then exit 0; fi
            sleep 0.1
        done
        exit 1
    fi
    exit 0 ;;
start) test -s "$state/tailscaled.state" ;;
enroll) test ! -e "$state/tailscaled.state" ;;
*) exit 2 ;;
esac
test ! -L "$state" && test ! -L "$runtime" && test ! -L "$proxy" || exit 1
test -d "$proxy"
# Only the socket directory is mounted. Its parent remains root-only on the host.
chmod 0711 "$proxy"
install -d -m 0700 "$runtime" "$state"
if ! docker network inspect "$name" >/dev/null 2>&1; then
    docker network create --driver bridge --label tagwerk.edge=isolated-v1 "$name" >/dev/null
fi
test "$(docker network inspect -f '{{.Driver}}:{{index .Labels "tagwerk.edge"}}:{{len .Containers}}' "$name")" = bridge:isolated-v1:0
rm -f "$runtime/ready" "$runtime/tailscaled.sock"
docker run -d --rm --name "$name" --label tagwerk.edge=isolated-v1 --pull never \
    --network "$name" --cap-drop ALL --security-opt no-new-privileges --read-only \
    --memory 256m --pids-limit 96 --log-driver none --tmpfs /tmp:rw,noexec,nosuid,size=8m \
    --mount "type=bind,src=$state,dst=/state" --mount "type=bind,src=$runtime,dst=/control" \
    --mount "type=bind,src=$proxy,dst=$proxy,readonly" \
    --mount type=bind,src=/usr/sbin/tailscaled,dst=/usr/sbin/tailscaled,readonly \
    --entrypoint /bin/sh "$image" -ec '
        until test -f /control/ready; do sleep 0.2; done
        exec /usr/sbin/tailscaled --tun=userspace-networking --statedir=/state \
            --socket=/control/tailscaled.sock --no-logs-no-support' >/dev/null
trap 'docker stop -t 5 "$name" >/dev/null || true' ERR
pid=$(docker inspect -f '{{.State.Pid}}' "$name")
test "$pid" -gt 1
test "$(readlink /proc/"$pid"/ns/net)" != "$(readlink /proc/self/ns/net)"
net=(nsenter -t "$pid" -n)
"${net[@]}" ip6tables -P OUTPUT DROP
"${net[@]}" iptables -P OUTPUT DROP
"${net[@]}" iptables -A OUTPUT -o lo -j ACCEPT
for cidr in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 198.18.0.0/15 224.0.0.0/3; do
    "${net[@]}" iptables -A OUTPUT -d "$cidr" -j REJECT
done
"${net[@]}" iptables -A OUTPUT -p tcp --dport 443 -j ACCEPT
touch "$runtime/ready"
for ((i=0;i<60;i++)); do
    if test -S "$runtime/tailscaled.sock"; then
        chmod 0600 "$runtime/tailscaled.sock"
        if test "$1" = enroll; then exit 0; fi
        # The local socket precedes the control connection on cold starts.
        for ((attempt=0;attempt<45;attempt++)); do
            if timeout 3 tailscale --socket="$runtime/tailscaled.sock" status --json |
                python3 -c 'import json,sys; sys.exit(json.load(sys.stdin)["BackendState"] != "Running")'
            then exit 0; fi
            sleep 1
        done
        break
    fi
    sleep 0.25
done
false
