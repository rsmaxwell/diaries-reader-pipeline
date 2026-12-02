pipeline {
  agent {
    kubernetes {
      yamlFile 'KubernetesPod.yaml'
    }
  }

  options {
    disableConcurrentBuilds()
    timestamps()
  }

  environment {
    FAMILY = 'linux'
    ARCHITECTURE = 'amd64'
  }

  stages {

    stage('prepare') {
      steps {
        container('tools') {
          dir('project') {
            echo "prepare the application (FAMILY=${env.FAMILY}, ARCH=${env.ARCHITECTURE})"
            checkout([
              $class: 'GitSCM',
              branches: [[name: '*/main']],
              userRemoteConfigs: [[url: 'https://github.com/rsmaxwell/diaries.git']],
              extensions: [
                [$class: 'SubmoduleOption',
                  disableSubmodules: false,
                  recursiveSubmodules: true,
                  parentCredentials: true,
                  reference: '',
                  trackingSubmodules: false
                ]
              ]
            ])
            sh('./scripts/prepare.sh')
          }
        }
      }
    }

    stage('verify') {
      environment {
        GRADLE_USER_HOME = '/home/gradle/.gradle-reader'
        DOCKER_HOST = 'tcp://127.0.0.1:2375'
        TESTCONTAINERS_HOST_OVERRIDE = '127.0.0.1'
      }
      steps {
        container('docker') {
          echo 'verify the disposable Docker service used by Testcontainers'
          sh('docker info')
        }
        container('gradle') {
          dir('project') {
            echo 'test diaries-reader and create its versioned fat JAR from the Gradle root'
            sh('''#!/bin/sh
              set -eu
              # Each multibranch job has its own cache. Jenkins serialises builds
              # of the same branch through disableConcurrentBuilds().
              if [ "${BRANCH_NAME:-main}" != main ]; then
                branch_key=$(printf '%s' "$BRANCH_NAME" | sha256sum | cut -d ' ' -f 1)
                branch_home="${GRADLE_USER_HOME}/branches/${branch_key}"
                install -d -m 0700 "${GRADLE_USER_HOME}/branches" "$branch_home"
                install -m 0600 "${GRADLE_USER_HOME}/gradle.properties" "$branch_home/gradle.properties"
                export GRADLE_USER_HOME="$branch_home"
              fi
              printf 'Effective GRADLE_USER_HOME=%s\n' "$GRADLE_USER_HOME"
              . ./build/buildinfo

              export BUILD_TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S')"
              export GIT_COMMIT="$(git -C diaries-reader rev-parse HEAD)"
              export GIT_BRANCH="$(git -C diaries-reader rev-parse --abbrev-ref HEAD)"
              export GIT_URL="$(git -C diaries-reader config --get remote.origin.url)"

              ./gradlew \
                :diaries-reader:clean \
                :diaries-reader:check \
                :diaries-reader:shadowJar \
                --no-daemon \
                --stacktrace \
                -PprojectVersion="${VERSION}"
            ''')
          }
        }
      }
      post {
        always {
          junit(
            allowEmptyResults: true,
            testResults: 'project/diaries-reader/build/test-results/test/*.xml'
          )
          archiveArtifacts(
            allowEmptyArchive: true,
            artifacts: 'project/diaries-reader/build/reports/**'
          )
        }
        success {
          archiveArtifacts(
            artifacts: 'project/diaries-reader/build/libs/diaries-reader-*-fat.jar',
            fingerprint: true
          )
        }
      }
    }

    stage('container smoke') {
      steps {
        container('docker') {
          echo 'build and smoke-test the non-root runtime image before publication'
          sh('sh ./scripts/smoke.sh')
        }
      }
    }

    stage('image') {
      environment {
        IMAGE_REGISTRY = 'docker.io'
        IMAGE_NAMESPACE = 'rsmaxwell'
        IMAGE_NAME = 'diaries-reader'
      }
      steps {
        container('buildkitd') {
          withCredentials([
            usernamePassword(
              credentialsId: 'docker-registry-creds',
              usernameVariable: 'DOCKER_USERNAME',
              passwordVariable: 'DOCKER_PASSWORD'
            )
          ]) {
            echo 'package the tested fat JAR and publish the Diaries Reader image'
            sh('sh ./scripts/image.sh')
          }
        }
      }
      post {
        success {
          archiveArtifacts(
            artifacts: 'project/diaries-reader/build/imageinfo',
            fingerprint: true
          )
        }
      }
    }
  }
}
