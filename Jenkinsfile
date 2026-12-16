// Pipeline Jenkins tương đương GitHub Actions (JD yêu cầu Jenkins/GitLab CI).
// Yêu cầu agent có Docker; credentials: 'ghcr-creds' (username/password), 'deploy-ssh' (SSH key).
pipeline {
  agent any
  options {
    timestamps()
    timeout(time: 30, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '20'))
    disableConcurrentBuilds()
  }
  environment {
    IMAGE = "ghcr.io/ngtbng12-debug/copd-backend"
    TAG   = "${env.GIT_COMMIT?.take(7) ?: 'local'}"
  }
  stages {
    stage('Lint & Unit test') {
      agent { docker { image 'node:22-alpine'; reuseNode true } }
      steps {
        dir('backend') {
          sh 'npm ci'
          sh 'npm run lint'
          sh 'npm test'
          sh 'npm audit --omit=dev --audit-level=high'
        }
      }
    }
    stage('Build image') {
      steps {
        sh "docker build --build-arg APP_VERSION=${TAG} -t ${IMAGE}:${TAG} backend"
      }
    }
    stage('Security scan') {
      parallel {
        stage('Trivy image') {
          steps {
            sh "docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.58.1 image --severity CRITICAL,HIGH --ignore-unfixed --exit-code 1 ${IMAGE}:${TAG}"
          }
        }
        stage('Gitleaks') {
          steps {
            sh 'docker run --rm -v "$PWD:/repo" zricethezav/gitleaks:v8.21.2 detect --source /repo --no-banner'
          }
        }
      }
    }
    stage('E2E (docker compose)') {
      steps {
        sh "BACKEND_TAG=${TAG} bash scripts/linux/e2e-test.sh"
      }
    }
    stage('Push image') {
      when { branch 'main' }
      steps {
        withCredentials([usernamePassword(credentialsId: 'ghcr-creds', usernameVariable: 'U', passwordVariable: 'P')]) {
          sh 'echo "$P" | docker login ghcr.io -u "$U" --password-stdin'
          sh "docker push ${IMAGE}:${TAG}"
        }
      }
    }
    stage('Deploy production') {
      when { branch 'main' }
      steps {
        input message: "Deploy ${TAG} lên production?", ok: 'Deploy'
        sshagent(credentials: ['deploy-ssh']) {
          sh "ssh -o StrictHostKeyChecking=accept-new deploy@\$DEPLOY_HOST 'cd /opt/copd && ./scripts/linux/deploy.sh ${TAG}'"
        }
      }
    }
  }
  post {
    always { sh 'docker compose --profile demo down -v || true' }
    failure { echo 'Pipeline lỗi - xem log stage tương ứng' }
  }
}
