#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/docker-compose.oggmysql.yml"
CONTAINER=demo_oggmysql_23ai

bash "${SCRIPT_DIR}/ensure_oggmysql_image.sh"

mkdir -p "${SCRIPT_DIR}/data"
running_before="$(docker inspect -f '{{.State.Running}}' "${CONTAINER}" 2>/dev/null || true)"
docker compose -f "${COMPOSE_FILE}" up -d --no-recreate
container_id="$(docker inspect -f '{{.Id}}' "${CONTAINER}")"
started_at="$(docker inspect -f '{{.State.StartedAt}}' "${container_id}")"

health_snapshot() {
  docker inspect -f '{{.State.Status}} {{.State.StartedAt}} {{if .State.Health}}{{.State.Health.Status}} {{.State.Health.FailingStreak}}{{else}}none 0{{end}}' "${container_id}"
}

wait_for_health() {
  local since="$1" attempt snapshot state observed status streak
  for ((attempt=0; attempt<60; attempt++)); do
    snapshot="$(health_snapshot)" || return 1
    read -r state observed status streak <<<"${snapshot}"
    if [[ "${state}" != running || "${observed}" != "${since}" ]]; then
      echo "ERROR: ${CONTAINER} stopped or was restarted outside this script." >&2
      return 1
    fi
    case "${status}" in
      healthy) return 0 ;;
      none)
        echo "ERROR: ${CONTAINER} has no Docker healthcheck." >&2
        return 1
        ;;
      unhealthy)
        if (( streak >= 3 )); then return 2; fi
        ;;
    esac
    sleep 5
  done
  echo "ERROR: ${CONTAINER} did not become healthy within 5 minutes." >&2
  return 1
}

echo "Wait for GoldenGate for MySQL."
rc=0
wait_for_health "${started_at}" || rc=$?
if (( rc == 2 )) && [[ "${running_before}" != true ]]; then
  # Recheck the same startup before taking action on a failed healthcheck.
  read -r state observed status streak <<<"$(health_snapshot)"
  if [[ "${state}" == running && "${observed}" == "${started_at}" ]]; then
    if [[ "${status}" == healthy ]]; then
      rc=0
    elif [[ "${status}" == unhealthy ]] && (( streak >= 3 )); then
      echo "WARN: ${CONTAINER} failed consecutive Docker healthchecks; restart the same container once." >&2
      if docker restart "${container_id}" >/dev/null; then
        started_at="$(docker inspect -f '{{.State.StartedAt}}' "${container_id}")"
        rc=0
        wait_for_health "${started_at}" || rc=$?
      fi
    fi
  fi
fi

if (( rc != 0 )); then
  docker inspect -f '{{json .State.Health}}' "${container_id}" >&2 || true
  docker logs --tail 80 "${container_id}" >&2 || true
  echo "ERROR: ${CONTAINER} is not healthy. See the MySQL migration recovery guide." >&2
  exit 1
fi
echo "OK: ${CONTAINER} is healthy."
echo "GoldenGate for MySQL URL: https://localhost:38443/"
