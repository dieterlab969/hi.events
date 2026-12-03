# GitHub Actions and Jenkins setup for GETKENKA

Use this guide to set up a two-branch delivery pipeline for an internal project. GETKENKA uses `develop` for integration and `production` for releases. GitHub Actions runs the required checks and deploys to Ubuntu. Jenkins builds the released source independently and archives the result.

```mermaid
flowchart LR
    PR[Pull request] --> CI[GitHub Actions checks]
    CI --> Merge[Reviewed merge to production]
    Merge --> Release[GitHub Actions deploys to Ubuntu]
    Merge --> Jenkins[Jenkins builds production]
    Release --> Health{Health check}
    Health -->|Pass| Active[Release stays active]
    Health -->|Fail| Rollback[Previous release restored]
```

## GETKENKA setup status

| Component | State |
| --- | --- |
| GitHub Actions | The workflow is pushed to the CI/CD ticket branch. A pull request run, required checks, and production environment credentials are pending GitHub admin access. |
| Jenkins | The `getkenka pipeline` job is created. It runs an inline copy of the `Jenkinsfile`, checks out `production`, and has two-minute SCM polling configured. |
| Repository webhook | The GitHub-to-Jenkins webhook is pending. The Jenkinsfile defines an SCM polling trigger that can build the release branch while webhook access is being arranged. |
| Ubuntu and VPS | The initial production release is live. The VPS forwards HTTPS requests to Ubuntu over WireGuard. The release rollback logic passed an isolated test. |

## 1. Configure GitHub Actions

Start with a pull request from a ticket branch to the integration branch. Add a workflow under `.github/workflows/`. In a new project, substitute the repository, integration branch, release branch, runtime versions, and build commands that match the project. The GETKENKA example is [getkenka.yml](.github/workflows/getkenka.yml).

```yaml
on:
  pull_request:
  merge_group:
  push:
    branches: [develop, production]
```

GitHub delivers these events directly to Actions. A pull request starts CI, a protected-branch merge results in a push, and `merge_group` reports checks for a merge queue if the repository uses one. A repository webhook is needed only when sending events to an external system such as Jenkins. [Workflow events](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows)

1. Open the pull request and check **Actions** or the PR’s **Checks** tab. Verify that backend style checks and PHPUnit suites run. Verify that frontend lint, type checks, and both SSR builds run.
2. Use a single required job that reports the outcome of all checks. In GETKENKA, **GETKENKA required checks** succeeds when the backend and frontend jobs both succeed. Keep this job name unique and run it for every pull request so the required result is always reported.
3. As a repository admin, add branch rules for `develop` and `production` under **Settings → Rules → Rulesets**, or use branch protection rules under **Settings → Branches**. Require pull requests and passing status checks. Choose **GETKENKA required checks** from GitHub Actions once it appears. Preserve the team’s approval requirements and restrict bypasses so a failed check blocks a merge. [Branch protection](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches)
4. Under **Settings → Environments**, create `production` and restrict it to the `production` branch. Add production-only secrets and variables using the names in the workflow. Use a separate staging environment and credentials when staging is configured. The GETKENKA secret names and server setup are in the [deployment runbook](DEPLOY_GETKENKA.md). [Deployment environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)
5. After review, merge the release PR into `production`. The push runs CI again. The deploy job receives the artifact for that exact commit, activates it on Ubuntu, and checks the public sign-in page and API. The release script restores the previous release if its health checks fail. Check the run’s job results and record the deployed commit.

## 2. Create and verify the Jenkins job

Use an account that can create, configure, and build Pipeline jobs. The Jenkins agent needs Git and the project’s build tools. GETKENKA uses PHP 8.3 with Composer and Node 22 with Yarn, as shown in [Jenkinsfile](Jenkinsfile). Store private repository credentials in Jenkins Credentials and use the credential ID in the job configuration. [Jenkins Pipeline setup](https://www.jenkins.io/doc/book/pipeline/getting-started/)

The GETKENKA job was created while the `Jenkinsfile` was awaiting merge. The authenticated setup sent Pipeline job XML to `POST /createItem?name=getkenka%20pipeline`, verified the job through its JSON API, and queued the first build. The job uses **Pipeline script** with a copy of the reviewed file in the Groovy sandbox, and its checkout step builds `production`. Move the definition to **Pipeline script from SCM** after the `Jenkinsfile` reaches that branch so future changes follow the release PR. The job checks out the public repository and can run independently of the admin token used for setup. [GETKENKA Jenkins job](https://build.getkenka.com/job/getkenka%20pipeline/) · [Jenkins Remote Access API](https://www.jenkins.io/doc/book/using/remote-access-api/)

1. Put the reviewed `Jenkinsfile` on the release branch. In Jenkins, select **New Item**, enter `getkenka pipeline`, and choose **Pipeline**. For a training project, use that project’s name, Git URL, and release branch in both the job settings and the Jenkinsfile.
2. In the **Pipeline** section, select **Pipeline script from SCM** and enter the following settings.

   | Setting | GETKENKA value |
   | --- | --- |
   | SCM | Git |
   | Repository URL | `https://github.com/dieterlab969/hi.events.git` |
   | Branch Specifier | `*/production` |
   | Script Path | `Jenkinsfile` |

3. Save and run **Build Now** once to establish the checkout revision. Confirm the build uses `production`, the frontend stage passes, and the build page lists the `getkenka-frontend.tar.gz` artifact.
4. The Jenkinsfile polls for source changes on a staggered two-minute schedule. In a training repository, merge an approved change into its release branch and wait for a new build to appear. Compare the checkout SHA with the branch tip. Also push a change to the integration branch and confirm the release job keeps its current revision. [Pipeline trigger syntax](https://www.jenkins.io/doc/book/pipeline/syntax/#triggers)

## 3. Configure a signed webhook for a Jenkins project

Use this setup when the team wants GitHub to notify Jenkins immediately after a push. GitHub Actions can keep its native event triggers while Jenkins receives the webhook. Complete the Jenkins job configuration and its first build before testing deliveries.

1. Confirm that Jenkins has the **GitHub** plugin and that the infrastructure owner has approved a reachable HTTPS receiver for this repository. Jenkins commonly uses `/github-webhook/`. Use the actual approved URL for your installation. Keep existing policies on a shared receiver in place. [Jenkins GitHub plugin](https://plugins.jenkins.io/github/)
2. Set up a random webhook secret in the approved secret manager. Configure the receiver to validate `X-Hub-Signature-256` against the original request body and check the repository identity before dispatch. Restrict the job’s SCM to its release branch. [Validating webhook deliveries](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries)
3. On GitHub, open **Settings → Webhooks → Add webhook**. Enter the approved HTTPS payload URL, choose `application/json`, enter the matching secret, keep SSL verification enabled, and subscribe to push events. Activate the hook. [Creating webhooks](https://docs.github.com/en/webhooks/using-webhooks/creating-webhooks)
4. Enable Jenkins’ GitHub push trigger for the job. With a declarative Pipeline, use `githubPush()` in the reviewed `triggers` block so the trigger is versioned with the job. Apply the Jenkinsfile by running a build. The Git plugin checks the configured SCM branch after notification. [GitHub plugin trigger](https://plugins.jenkins.io/github/)
5. Check **Recent Deliveries** on GitHub for the initial ping. Then merge a change into the training release branch and check the push delivery and Jenkins build. Compare the payload’s `ref` and `after` SHA with the Jenkins checkout. A successful delivery confirms that the receiver accepted the request. The Jenkins build confirms that the project reacted to it. [Webhook events and payloads](https://docs.github.com/en/webhooks/webhook-events-and-payloads)

## Practice in a training repository

| Exercise | Evidence to collect |
| --- | --- |
| Open a PR with a deliberate lint violation on a changed line. | The frontend job and the required check fail. The merge is blocked by the repository rule. |
| Fix the violation and merge an approved training release PR. | The required check passes. The staging build uses the merged SHA. The Jenkins job archives the same revision. |
| Deliver a push event for the training release branch if a webhook is enabled. | GitHub records the delivery, and Jenkins checks out the matching commit. An integration-branch push leaves the release revision unchanged. |
| Simulate a failed health check in the training environment. | The deployment reports failure, the previous release becomes active, and its health check succeeds. |

For a real deployment failure, follow the [GETKENKA rollback procedure](DEPLOY_GETKENKA.md#health-checks-and-rollback). Record the workflow run, Jenkins build, and commit SHA in the incident notes. Leave credential values and raw authorization headers in their secret stores.
