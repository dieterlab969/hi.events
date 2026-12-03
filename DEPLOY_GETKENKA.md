# GETKENKA delivery

For first-time setup, webhook configuration, and a staging exercise, see the [CI/CD training guide](GETKENKA_CI_CD_TRAINING.md).

Pull requests, merge queue checks, and pushes to `develop` and `production` run the GETKENKA GitHub Actions workflow. Require the **GETKENKA required checks** job on both branches and require changes to go through a pull request. The job succeeds only when the backend and frontend jobs pass. Use the `production` branch for Ubuntu releases.

## Checks and builds

The backend job installs Composer dependencies from `composer.lock`, checks PHP with Pint, and runs the unit and feature suites against an isolated PostgreSQL 15 service. The frontend job installs the Yarn lockfile, lints changed TypeScript lines, type-checks the entire frontend, and builds both React SSR bundles. The upstream checkout has existing ESLint violations, so the lint gate applies to changed lines. The `lingui/no-unlocalized-strings` rule is omitted from this gate because it crashes with the locked TypeScript version.

A production push packages the exact tested commit and its frontend builds. The deploy job waits for the required check, reads the `production` environment, and sends the artifact to Ubuntu through the VPS and WireGuard. GitHub Actions handles deployment. Jenkins builds the production branch independently and archives the SSR bundles.

## GitHub settings

- Restrict the GitHub Actions `production` environment to the `production` branch. Keep staging variables and secrets in a separate `staging` environment if one is configured. The local alpha site has its own environment files.
- Set `DEPLOY_SSH_KEY` and `DEPLOY_KNOWN_HOSTS` as `production` environment secrets. Use a dedicated key and pin both server host keys from trusted copies. The VPS authorized key should permit forwarding only to the Ubuntu SSH port. The Ubuntu authorized key should use `scripts/getkenka/ssh-deploy.sh` as a forced command with forwarding and TTY access disabled.
- Set `DEPLOY_BASTION_HOST`, `DEPLOY_BASTION_PORT`, `DEPLOY_BASTION_USER`, `DEPLOY_HOST`, and `DEPLOY_USER` as `production` environment variables. The Ubuntu host uses its WireGuard address `10.0.0.2`.
- Leave production deployment approvals at the pull-request level so the release job can start automatically after merge. Preserve any existing review requirements on the protected branches.

## Jenkins job

The `getkenka pipeline` job checks out `production` and polls that branch on a staggered two-minute schedule. It was initialized with an inline copy of the repository’s `Jenkinsfile`. The first build records the SCM revision for polling. The Ubuntu Jenkins agent needs Git, PHP 8.3 with Composer, Node/npm, and access to the public GitHub repository and package registries. The [training guide](GETKENKA_CI_CD_TRAINING.md#2-create-and-verify-the-jenkins-job) covers creating an equivalent job and moving its definition into source control.

## Ubuntu setup and VPS cutover

The Ubuntu checkout is `/var/www/getkenka`. Run `scripts/getkenka/setup-ubuntu.sh` as an administrator for the fresh installation. It installs PostgreSQL and the matching PHP PostgreSQL module, initializes the private environment files, installs the app-specific PHP-FPM pool and SSR systemd service, and enables the Ubuntu Nginx server block. Install Node 22 under the deployment user and point `/var/www/getkenka/.deploy/node` at the Node installation directory containing `bin/node` and `bin/npm`.

Before switching public traffic, build the first production revision and assemble the same archive as the workflow. Create a tar archive with `git archive`, append the built `frontend/dist`, then gzip it. On Ubuntu, run the following as the deployment user with the archive and full commit SHA for that revision.

```bash
/var/www/getkenka/.deploy/bin/deploy-release.sh bootstrap "$release_sha" < "$release_archive"
```

The Ubuntu server block uses the existing port 80 listener for the VPS at `10.0.0.1` and `127.0.0.1:18084` for local health checks. It allows only the VPS and loopback addresses. From the VPS, verify that `curl -fsS -H 'Host: getkenka.com' http://10.0.0.2/api/up` returns `{"status":"ok"}`. Then run `scripts/getkenka/switch-vps.sh` as a VPS administrator. It backs up `/etc/nginx/sites-available/getkenka.com.conf`, keeps TLS on the VPS, and restores the backup if the config test or health check fails.

Production database and application keys live in the permission-restricted `backend.env` on Ubuntu. The fresh installation logs mail locally. Configure the production mail provider and Stripe credentials through the approved secret manager before using those integrations.

## Health checks and rollback

Each deployment checks the sign-in page, database-backed sitemap, and JSON health endpoint through both the Ubuntu listener and the public domain. A failed check restores the previous release symlink, restarts the frontend, and fails the GitHub deployment. Application storage and environment files are shared across releases.

To restore the last healthy release manually, run this on Ubuntu as the deployment user.

```bash
/var/www/getkenka/.deploy/bin/deploy-release.sh rollback
```

The command verifies the restored release before reporting success. Deployment logs are private files in `/var/www/getkenka/.deploy/shared`. The workflow prints the log path for failed deployments.

Release rollback changes application code and leaves PostgreSQL migrations in place. Deploy migrations that are compatible with both the new and previous application versions. For a database incident, follow the server’s backup and restore procedure separately.

To restore the former VPS route, copy the backup path printed by `switch-vps.sh` over `/etc/nginx/sites-available/getkenka.com.conf`, run `sudo nginx -t`, then reload Nginx with `sudo systemctl reload nginx`.
