#!/usr/bin/env bash
# Operate on the already provisioned VM. No image upgrade, data initialization,
# secret upload or application schema change belongs in this operation.
set -euo pipefail
[[ $# == 1 && ( $1 == check || $1 == apply ) ]]
[[ "$(hostname -s)" == db-server-1 ]]
unset DOCKER_CONTEXT DOCKER_HOST COMPOSE_FILE COMPOSE_PROJECT_NAME
export DOCKER_HOST=unix:///var/run/docker.sock
[[ "$(docker info --format '{{.Swarm.LocalNodeState}}')" == inactive ]]
cd /srv/makepad/postgres
exec 9<.
flock -n 9
project=postgres
container=postgres-postgres-1
service=postgres
image=postgres:16-alpine@sha256:721873c34ceb9f8d8fc265984940dc982404c105f19ad51be9fdc5970a6080ea
data=/var/lib/makepad/postgres
export MAKEPAD_POSTGRES_BRIO_IDENTITY_BACKUP_DB_HOST=65.21.134.125
compose=(docker compose --project-name "$project" --env-file envs/production/.env.db -f compose.host.yml)
# Match the pinned engine, local data directory and read-only credential mounts
# in both the host's Compose model and the existing container before any start.
verify() {
  "${compose[@]}" config --format json | python3 -c '
import json, re, subprocess, sys
service, container, project, image, data = sys.argv[1:]
def require(ok):
    if not ok:
        raise SystemExit("Unexpected database deployment. Manual review required.")
model = json.load(sys.stdin)
spec = model["services"][service]
current, = json.loads(subprocess.check_output(["docker", "inspect", "--type", "container", container]))
labels = current["Config"]["Labels"]
require(model["name"] == project == labels["com.docker.compose.project"])
require(labels["com.docker.compose.service"] == service)
require(spec["image"] == image == current["Config"]["Image"])
require(spec["network_mode"] == current["HostConfig"]["NetworkMode"] == "host")
require(not current["HostConfig"]["Privileged"])
expected = {v["target"]: (v["source"], not v.get("read_only", False)) for v in spec["volumes"] if v["type"]=="bind"}
actual = {v["Destination"]: (v["Source"],v["RW"]) for v in current["Mounts"] if v["Type"]=="bind"}
require(expected == actual and len(actual) == len(current["Mounts"]) == len(spec["volumes"]))
require(expected["/var/lib/postgresql/data"] == (data, True))
require(all(not rw for target, (_,rw) in expected.items() if target != "/var/lib/postgresql/data"))
require(current["State"]["Status"] in ("running","exited"))
require(not current["State"]["Restarting"] and not current["State"]["Paused"])
require(spec.get("command") == current["Config"]["Cmd"])
require(re.fullmatch("[a-f0-9]{64}", current["Id"]))
print(current["Id"], current["State"]["Status"])
' "$service" "$container" "$project" "$image" "$data"
}
state=$(verify)
read -r id status <<< "$state"
if [[ $1 == apply && $status == exited ]]; then
  # Inspect persisted data without running the database entrypoint. A missing
  # bind source must fail instead of creating an empty database directory.
  docker run --rm --pull never --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges --user 70:70 --entrypoint /bin/sh \
    --mount "type=bind,source=$data,target=/existing,readonly" \
    "$image" -ec 'test "$(cat /existing/PG_VERSION)" = 16 && test -s /existing/global/pg_control'
  [[ "$(verify)" == "$state" ]]
  docker start "$id" >/dev/null
  for ((i=0; i<60; i++)); do
    [[ "$(docker inspect --format '{{.State.Health.Status}}' "$id")" != starting ]] && break
    sleep 2
  done
fi
[[ "$(verify)" == "$id running" ]]
[[ "$(docker inspect --type container --format '{{.State.Health.Status}}' "$id")" == healthy ]]
echo "Verified healthy standalone $service on db-server-1."
