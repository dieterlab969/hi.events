pipeline {
    agent any

    options {
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '10', artifactNumToKeepStr: '5'))
        skipDefaultCheckout()
        timeout(time: 20, unit: 'MINUTES')
    }

    triggers {
        pollSCM('H/2 * * * *')
    }

    stages {
        stage('Check out production') {
            steps {
                git branch: 'production', url: 'https://github.com/dieterlab969/hi.events.git'
            }
        }

        stage('Install backend dependencies') {
            steps {
                dir('backend') {
                    sh 'php8.3 /usr/bin/composer install --no-dev --prefer-dist --no-progress --no-interaction --optimize-autoloader'
                }
            }
        }

        stage('Build frontend') {
            steps {
                dir('frontend') {
                    sh '''
                        npm exec --yes --package=node@22 --package=yarn@1.22.22 -- sh -ec '
                            yarn install --frozen-lockfile --non-interactive
                            env -i PATH="$PATH" HOME="$HOME" NODE_OPTIONS=--max-old-space-size=6144 npm run build:ssr:client
                            env -i PATH="$PATH" HOME="$HOME" NODE_OPTIONS=--max-old-space-size=6144 npm run build:ssr:server
                        '
                    '''
                }
                sh 'tar -czf getkenka-frontend.tar.gz frontend/dist'
                archiveArtifacts artifacts: 'getkenka-frontend.tar.gz', fingerprint: true
            }
        }
    }
}
