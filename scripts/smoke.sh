#!/bin/sh

set -eu

log() {
    printf '%s\n' "$*"
}

die() {
    log "ERROR: $*" >&2
    exit 1
}

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) \
    || die "Could not determine the script directory."
PIPELINE_DIR=$(dirname -- "${SCRIPT_DIR}")
SOURCE_DIR=${SOURCE_DIR:-"${PIPELINE_DIR}/project"}
DOCKERFILE="${SCRIPT_DIR}/files/Dockerfile"
WEB_CONFIG="${SCRIPT_DIR}/files/smoke-diaries-reader.json"
MQTT_CONFIG="${SCRIPT_DIR}/files/smoke-mosquitto.conf"

BUILD_NUMBER=${BUILD_NUMBER:-local}
case "${BUILD_NUMBER}" in
    *[!A-Za-z0-9_.-]*) die "BUILD_NUMBER contains unsafe characters." ;;
esac

SUFFIX="${BUILD_NUMBER}"
IMAGE="diaries-reader-pipeline-smoke:${SUFFIX}"
NETWORK="diaries-reader-smoke-${SUFFIX}"
BROKER="diaries-reader-smoke-mqtt-${SUFFIX}"
WEB="diaries-reader-smoke-app-${SUFFIX}"

for file in "${DOCKERFILE}" "${WEB_CONFIG}" "${MQTT_CONFIG}"; do
    [ -f "${file}" ] || die "Required smoke-test file not found: ${file}"
done

cleanup() {
    docker rm -f "${WEB}" "${BROKER}" >/dev/null 2>&1 || true
    docker network rm "${NETWORK}" >/dev/null 2>&1 || true
}
trap cleanup EXIT HUP INT TERM

cleanup

docker build \
    --file "${DOCKERFILE}" \
    --tag "${IMAGE}" \
    --build-arg VERSION="smoke-${SUFFIX}" \
    "${SOURCE_DIR}"

docker network create "${NETWORK}" >/dev/null

docker create \
    --name "${BROKER}" \
    --network "${NETWORK}" \
    --network-alias diaries-reader-smoke-mqtt \
    eclipse-mosquitto:2.0.22 >/dev/null
docker cp "${MQTT_CONFIG}" "${BROKER}:/mosquitto/config/mosquitto.conf"
docker start "${BROKER}" >/dev/null

broker_attempt=0
until docker exec "${BROKER}" mosquitto_pub \
        --host 127.0.0.1 \
        --topic pipeline/smoke \
        --message ready >/dev/null 2>&1; do
    broker_attempt=$((broker_attempt + 1))
    if [ "${broker_attempt}" -ge 20 ]; then
        docker logs "${BROKER}" >&2 || true
        die "The disposable Mosquitto broker did not become ready."
    fi
    sleep 1
done

log "Publish retained manifest for empty smoke-test projection."
docker exec "${BROKER}" mosquitto_pub \
    --host 127.0.0.1 \
    --topic diaries/manifest \
    --qos 1 \
    --retain \
    --message '{"schemaVersion":1,"counts":{"diaries":0,"pages":0,"fragments":0,"marquees":0,"images":0}}' \
    || die "Could not publish the retained projection manifest."

docker create \
    --name "${WEB}" \
    --network "${NETWORK}" \
    --env DIARIES_READER_MQTT_USERNAME=smoke-reader \
    --env DIARIES_READER_MQTT_PASSWORD=smoke-password \
    "${IMAGE}" >/dev/null
docker cp "${WEB_CONFIG}" "${WEB}:/config/diaries-reader.json"
docker start "${WEB}" >/dev/null

attempt=0
while [ "${attempt}" -lt 40 ]; do
    status=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "${WEB}")
    case "${status}" in
        healthy) break ;;
        unhealthy)
            docker logs "${WEB}" >&2 || true
            die "The Diaries web smoke container became unhealthy."
            ;;
    esac
    attempt=$((attempt + 1))
    sleep 1
done

[ "${status}" = "healthy" ] || {
    docker logs "${WEB}" >&2 || true
    die "The Diaries web smoke container did not become healthy."
}

[ "$(docker inspect --format '{{.Config.User}}' "${WEB}")" = "diaries" ] \
    || die "The Diaries web image is not configured to run as the diaries user."

docker exec "${WEB}" wget --quiet --output-document=- \
    http://127.0.0.1:8082/health/live >/dev/null
docker exec "${WEB}" wget --quiet --output-document=- \
    http://127.0.0.1:8082/health/ready >/dev/null

log "Diaries web runtime image smoke test passed."
