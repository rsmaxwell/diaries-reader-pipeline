# diaries-reader-pipeline

This repository contains the Jenkins pipeline which verifies and publishes the
production image for `rsmaxwell/diaries-reader`.

`diaries-reader` is the server-side, read-only HTTP projection of the canonical
Diaries retained MQTT model. This pipeline does not build a replacement for the
existing Angular `diaries-editor`; that application remains the editor, and
`diaries-responder` remains responsible for validation, persistence, MQTT RPC,
locking and canonical retained publication.

## Source and build boundary

The pipeline checks out `https://github.com/rsmaxwell/diaries.git` with its Git
submodules recursively. This is required because `diaries-reader` is both a Git
submodule and the `:diaries-reader` child of the parent Gradle build. The wrapper,
settings and version catalog come from the `diaries` parent repository.

The pipeline never creates a nested Gradle root inside `diaries-reader`.

## Files

- `Jenkinsfile` defines source preparation, verification and image publication.
- `KubernetesPod.yaml` provides tools, Gradle, a private Docker daemon for
  Testcontainers, and rootless BuildKit.
- `scripts/image.sh` applies the standard Diaries version/tag convention,
  configures isolated registry credentials and publishes the image.
- `scripts/smoke.sh` builds and exercises the runtime image before publication.
- `scripts/files/Dockerfile` packages the already-tested fat JAR without
  rebuilding it.

## Pipeline stages

### prepare

Checks out the parent `diaries` repository and all required submodules, then
runs the parent's `scripts/prepare.sh`. The generated `build/buildinfo` decides
whether the build is a release, integration build or local snapshot.

### verify

Runs these qualified tasks from the parent Gradle root:

```text
:diaries-reader:clean
:diaries-reader:check
:diaries-reader:shadowJar
```

The prepared version is supplied as `-PprojectVersion`. JUnit XML, coverage and
other Gradle reports are retained, and the fat JAR is archived and
fingerprinted.

The Gradle container connects to the private Docker-in-Docker sidecar so the
Testcontainers test must actually start disposable Mosquitto. A failed Docker
preflight fails the build instead of silently reducing MQTT integration
coverage. The Jenkins Kubernetes service account/namespace must therefore
permit the privileged Docker sidecar declared in `KubernetesPod.yaml`.

### container smoke

Builds the runtime-only CI image from the tested fat JAR, starts it beside a
disposable Mosquitto broker, waits for readiness, exercises both health routes,
and verifies that the configured runtime user is `diaries`. All smoke-test
containers and their isolated network are removed before the stage finishes.
The smoke configuration contains no real credentials or diary data.

### image

Packages the versioned fat JAR into the non-root Java runtime image, adds OCI
version/source labels, and publishes it to Docker Hub. The Docker build context
is the checked-out `diaries` parent, which is necessary for a Gradle subproject;
only the fat JAR is admitted by the pipeline Docker ignore file.

This component has no Maven/Archiva deploy stage because `diaries-reader` is
delivered as a runnable container rather than as a library consumed by another
Gradle project.

## Image names and tags

The default repository is:

```text
docker.io/rsmaxwell/diaries-reader
```

Every image receives the immutable prepared version tag. It also receives one
convenience tag based on the prepared repository:

| Build kind | Example immutable tag | Convenience tag |
| --- | --- | --- |
| exact parent `vX.Y.Z` tag | `1.2.3` | `latest` |
| Jenkins integration build | `1.2.4-build-123` | `integration` |
| ad-hoc snapshot | `1.2.4-SNAPSHOT` | `snapshot` |

The pipeline writes and archives `diaries-reader/build/imageinfo`, including the
published image reference and exact `diaries-reader` source commit.

## Jenkins requirements

- Kubernetes cloud support for `yamlFile` pod templates;
- credential `docker-registry-creds` as username/password;
- access to the Gradle cache PVC named `gradle-pvc`;
- permission to run the private privileged Docker sidecar;
- outbound access to GitHub, Maven repositories, Docker Hub and the container
  registries used by Testcontainers;
- standard Pipeline, Git, Credentials, JUnit and Artifact Manager steps.

Registry credentials are written only to a mode-0700 temporary directory and
removed when publication finishes. They are not written to a user's normal
Docker configuration or copied into the image.

## Output

- versioned `diaries-reader-*-fat.jar` with build/source metadata;
- JUnit and JaCoCo reports;
- `docker.io/rsmaxwell/diaries-reader:<version>`;
- the matching `latest`, `integration` or `snapshot` convenience tag;
- archived `imageinfo` publication metadata.

Deployment remains additive and side-by-side with `diaries-editor` and
`diaries-responder`. Rolling back this image must not redirect or remove the
editor or alter responder/database/MQTT state.

## Gradle cache isolation (0063-DEF)

The `verify` stage uses `/home/gradle/.gradle-reader` on the existing
`gradle-pvc`. The builder provisioning script installs the managed
`gradle.properties` here with mode `0600` and UID/GID `1000:1000`. Main-branch
builds use that home directly; other Jenkins multibranch jobs use a stable
SHA-256 branch-key subdirectory and copy the same managed properties there.
`disableConcurrentBuilds()` prevents two builds of the same branch from
sharing a writable Gradle journal. The Responder uses a different home.
