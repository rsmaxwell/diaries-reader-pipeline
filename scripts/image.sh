#!/bin/sh

set -eu

# Build and push the Diaries web image from the fat JAR produced by the verify
# stage. Unlike the application Dockerfile used for local multi-stage builds,
# this CI Dockerfile packages the already-tested, explicitly versioned artifact.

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
WEB_BUILD_DIR="${SOURCE_DIR}/diaries-reader/build"
BUILD_INFO_FILE="${SOURCE_DIR}/build/buildinfo"
IMAGE_INFO_FILE="${WEB_BUILD_DIR}/imageinfo"
DOCKERFILE_DIR="${SCRIPT_DIR}/files"

[ -f "${BUILD_INFO_FILE}" ] \
    || die "Build information file not found: ${BUILD_INFO_FILE}"

# shellcheck disable=SC1090
. "${BUILD_INFO_FILE}"

required_vars='
REPOSITORY
VERSION
IMAGE_REGISTRY
IMAGE_NAME
DOCKER_USERNAME
DOCKER_PASSWORD
'

for var in ${required_vars}; do
    eval "value=\${${var}-}"
    [ -n "${value}" ] || die "${var} is not set or empty."
done

for command_name in buildctl-daemonless.sh base64 mktemp date git; do
    command -v "${command_name}" >/dev/null 2>&1 \
        || die "Required command not found on PATH: ${command_name}"
done

[ -f "${DOCKERFILE_DIR}/Dockerfile" ] \
    || die "Pipeline Dockerfile not found: ${DOCKERFILE_DIR}/Dockerfile"

set -- "${WEB_BUILD_DIR}"/libs/diaries-reader-*-fat.jar
[ "$#" -eq 1 ] && [ -f "$1" ] \
    || die "Expected exactly one Diaries web fat JAR under ${WEB_BUILD_DIR}/libs."

FAT_JAR=$1
case "$(basename -- "${FAT_JAR}")" in
    *-"${VERSION}"-fat.jar) ;;
    *) die "Fat JAR does not contain the prepared version ${VERSION}: ${FAT_JAR}" ;;
esac

if [ -n "${IMAGE_NAMESPACE:-}" ]; then
    IMAGE_REPO="${IMAGE_REGISTRY}/${IMAGE_NAMESPACE}/${IMAGE_NAME}"
else
    IMAGE_REPO="${IMAGE_REGISTRY}/${IMAGE_NAME}"
fi

IMAGE_TAG="${VERSION}"
EXTRA_TAG=""
case "${REPOSITORY}" in
    releases) EXTRA_TAG="latest" ;;
    integration) EXTRA_TAG="integration" ;;
    snapshots) EXTRA_TAG="snapshot" ;;
esac

NAMES="${IMAGE_REPO}:${IMAGE_TAG}"
if [ -n "${EXTRA_TAG}" ]; then
    NAMES="${NAMES},${IMAGE_REPO}:${EXTRA_TAG}"
fi

WEB_GIT_COMMIT=$(git -C "${SOURCE_DIR}/diaries-reader" rev-parse HEAD)
WEB_GIT_URL=$(git -C "${SOURCE_DIR}/diaries-reader" config --get remote.origin.url || true)
BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)

log "SOURCE_DIR=${SOURCE_DIR}"
log "FAT_JAR=${FAT_JAR}"
log "VERSION=${VERSION}"
log "REPOSITORY=${REPOSITORY}"
log "IMAGE_REPO=${IMAGE_REPO}"
log "NAMES=${NAMES}"

DOCKER_CONFIG=$(mktemp -d "${TMPDIR:-/tmp}/diaries-reader-docker-config.XXXXXX") \
    || die "Could not create a temporary Docker configuration directory."
export DOCKER_CONFIG

cleanup() {
    rm -rf "${DOCKER_CONFIG}"
}
trap cleanup EXIT HUP INT TERM

umask 077
AUTH=$(printf '%s:%s' "${DOCKER_USERNAME}" "${DOCKER_PASSWORD}" \
    | base64 \
    | tr -d '\n')

case "${IMAGE_REGISTRY}" in
    docker.io)
        cat > "${DOCKER_CONFIG}/config.json" <<EOF
{
  "auths": {
    "docker.io": { "auth": "${AUTH}" },
    "https://index.docker.io/v1/": { "auth": "${AUTH}" }
  }
}
EOF
        ;;
    *)
        cat > "${DOCKER_CONFIG}/config.json" <<EOF
{
  "auths": {
    "${IMAGE_REGISTRY}": { "auth": "${AUTH}" }
  }
}
EOF
        ;;
esac

[ -s "${DOCKER_CONFIG}/config.json" ] \
    || die "Could not create Docker registry authentication."

buildctl-daemonless.sh build \
    --frontend dockerfile.v0 \
    --local context="${SOURCE_DIR}" \
    --local dockerfile="${DOCKERFILE_DIR}" \
    --opt build-arg:VERSION="${VERSION}" \
    --opt build-arg:BUILD_DATE="${BUILD_DATE}" \
    --opt build-arg:VCS_REF="${WEB_GIT_COMMIT}" \
    --opt build-arg:SOURCE_URL="${WEB_GIT_URL}" \
    --output "type=image,\"name=${NAMES}\",push=true"

mkdir -p "${WEB_BUILD_DIR}"
cat > "${IMAGE_INFO_FILE}" <<EOF
IMAGE_REPO="${IMAGE_REPO}"
IMAGE_TAG="${IMAGE_TAG}"
IMAGE="${IMAGE_REPO}:${IMAGE_TAG}"
SOURCE_COMMIT="${WEB_GIT_COMMIT}"
EOF

log "imageinfo:"
cat "${IMAGE_INFO_FILE}"
