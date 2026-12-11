# HeaderCheck

## Overview

HeaderCheck is a web service that audits a website's security. Give it a URL and it checks six key HTTP security headers, reads the TLS certificate's expiry date, and returns a grade.

This project focuses on the AWS DevOps side of HeaderCheck: running the containerised app in production on AWS, and automating how it's built, secured, deployed and verified.

I built the infrastructure with Terraform, packaged the app with Docker, ran it on Amazon ECS Fargate behind an Application Load Balancer, and automated delivery with GitHub Actions using OIDC, so no AWS keys are stored anywhere.

Along the way I migrated a console-built stack to Terraform without downtime, split CI/CD access into read-only and deploy roles, added a vulnerability scan that blocks fixable High and Critical CVEs before an image reaches the registry, and made the pipeline prove each release is actually live and serving correctly.

**Live:** https://tm.abdirahimabdi.co.uk

> To keep costs down, the stack is torn down when it isn't in use and rebuilt on demand from the pipeline. If the link doesn't load, it's switched off.

![HeaderCheck checking a website](screenshots/live-result.png)

## Table of Contents

- [Architecture](#architecture)
- [Deployment Evidence](#deployment-evidence)
- [Development Workflow](#development-workflow)
- [Technology Stack](#technology-stack)
- [Repository Structure](#repository-structure)
- [Infrastructure as Code with Terraform](#infrastructure-as-code-with-terraform)
- [Docker and Container Security](#docker-and-container-security)
- [CI/CD with GitHub Actions](#cicd-with-github-actions)
- [IAM and Security](#iam-and-security)
- [Monitoring and Health Checks](#monitoring-and-health-checks)
- [Local Setup](#local-setup)
- [Reproducing the AWS Infrastructure](#reproducing-the-aws-infrastructure)
- [Running Costs](#running-costs)
- [Challenges and Solutions](#challenges-and-solutions)
- [Project Status](#project-status)

## Architecture

HeaderCheck runs on AWS in containers. Terraform manages all of the infrastructure, and GitHub Actions builds, deploys and verifies every change.

The main components are:

- **Amazon VPC:** the private network, across two availability zones.
- **Public and private subnets:** the load balancer and NAT gateway sit in public subnets; the containers sit in private subnets with no public IPs.
- **Application Load Balancer (ALB):** the single HTTPS entry point. It terminates TLS with an ACM certificate and redirects HTTP to HTTPS.
- **Amazon ECS with Fargate:** runs two copies of the app, one per availability zone, without any servers to manage.
- **NAT gateway:** lets the containers make outbound requests to the websites being checked, while nothing on the internet can reach them.
- **Amazon ECR:** stores the Docker images, each tagged with the Git commit it was built from.
- **Route 53:** points `tm.abdirahimabdi.co.uk` at the load balancer with an alias record.
- **Amazon CloudWatch:** collects the container logs.
- **Amazon S3:** stores the Terraform state, with locking.
- **GitHub Actions with OIDC:** automates checks and deployments using temporary AWS credentials.

### Architecture diagram

![HeaderCheck AWS architecture](screenshots/architecture.png)

### Application traffic flow

1. A user opens `https://tm.abdirahimabdi.co.uk`.
2. Route 53 resolves the name to the Application Load Balancer.
3. The load balancer terminates TLS and forwards the request on port 8080 to a healthy Fargate task.
4. To check a website, the app makes an outbound request through the NAT gateway. Only the response headers are read.
5. The app returns the grade, with its own six security headers on every response.
6. Container logs go to CloudWatch.

### Deployment flow

1. A change is merged into `main`.
2. GitHub Actions logs in to AWS with OIDC, as the deploy role.
3. The pipeline builds the image, tags it with the Git commit, starts it and checks `/health`, and scans it with Grype.
4. The image is pushed to ECR.
5. Terraform plans and applies the new image tag, which creates a new task definition revision and starts a rolling deployment.
6. The pipeline waits for ECS to stabilise, checks that the new image is the one actually running, then smoke-tests the live site.

## Deployment Evidence

**1. Deploy pipeline: build, deploy and smoke test all passing**

A merge to `main` built, scanned, deployed and verified the release in about five minutes.

![Deploy Pipeline run: build, deploy and smoke-test all green](screenshots/pipeline-run.png)

**2. Smoke test against the live site**

After the deploy, the pipeline called the live site from outside AWS: `/health` returned 200 and all six security headers were present.

![Smoke-test job summary: /health and all six headers passing](screenshots/smoke-test-summary.png)

**3. HeaderCheck running live**

HeaderCheck graded its own live domain **A**, with all six security headers present.

![HeaderCheck grading tm.abdirahimabdi.co.uk](screenshots/live-grade.png)

## Development Workflow

Every change is tracked in [GitHub Issues](https://github.com/AbdirahimGit/ECS-HeaderCheck-Project/issues) and goes through the same flow:

1. Open an issue with acceptance criteria.
2. Create a branch named after it, e.g. `46-smoke-test`.
3. Make the change and test it locally.
4. Open a pull request. Infrastructure changes are linted and planned automatically, and the plan appears in the pull request's checks.
5. Merge into `main`. The pipeline deploys and verifies it.
6. Close the issue with the evidence.

## Technology Stack

| Area | Technology |
|---|---|
| Cloud provider | AWS (eu-west-2) |
| Infrastructure as code | Terraform, 4 modules, S3 remote state |
| Containerisation | Docker, multi-stage build |
| Container orchestration | Amazon ECS on Fargate |
| Container registry | Amazon ECR, immutable tags |
| Load balancing and TLS | Application Load Balancer, AWS Certificate Manager |
| DNS | Route 53 (domain registered at Porkbun) |
| CI/CD | GitHub Actions |
| Authentication | GitHub OIDC and AWS IAM |
| Vulnerability scanning | Grype |
| Logging | Amazon CloudWatch Logs |
| Application | Python 3.12, FastAPI, uvicorn |

## Repository Structure

```text
ECS-Project/
├── .github/
│   └── workflows/
│       ├── pr-checks.yml     # fmt, validate, tflint and plan on pull requests
│       ├── deploy.yml        # build → deploy → smoke-test on merge to main
│       └── destroy.yml       # manual, confirmed teardown of the hourly-cost parts
├── app/
│   ├── main.py               # FastAPI app: /check, /health, security headers
│   ├── index.html
│   ├── static/               # CSS and JavaScript (no inline code, for the CSP)
│   └── requirements.txt
├── bootstrap/                # One-off: GitHub OIDC provider, plan and deploy roles
├── infra/
│   ├── modules/
│   │   ├── network/          # VPC, subnets, IGW, NAT, route tables
│   │   ├── security_groups/  # ALB and task security groups
│   │   ├── alb/              # Load balancer, target group, listeners
│   │   └── ecs/              # Cluster, log group, role, task definition, service
│   ├── providers.tf          # Provider versions, S3 backend, default tags
│   ├── main.tf               # Wires the modules together
│   ├── variables.tf
│   ├── outputs.tf
│   ├── data.tf               # Look-ups: ACM certificate, Route 53 zone
│   ├── ecr.tf                # ECR repository and lifecycle policy
│   └── dns.tf                # Alias record → ALB
├── screenshots/
├── dockerfile
├── .dockerignore
└── README.md
```

The `bootstrap/` folder has its own Terraform state. It creates the identity the pipeline uses, so it has to exist before the pipeline can run.

## Infrastructure as Code with Terraform

All the AWS infrastructure is defined in Terraform under `infra/`. Nothing is created by hand.

The app originally ran on infrastructure I built in the AWS console. I rebuilt it in Terraform as a parallel stack, tested it before switching any traffic, then moved DNS across and decommissioned the old stack, with no downtime.

### Modules

Modules only talk to each other through outputs and variables, which the root module wires together:

| Module | Creates | Uses from other modules |
|---|---|---|
| `network` | VPC, 2 public and 2 private subnets, internet gateway, NAT, routing | — |
| `security_groups` | ALB and task security groups | VPC ID |
| `alb` | Load balancer, target group, HTTP→HTTPS redirect, HTTPS listener | VPC, public subnets, ALB security group, certificate |
| `ecs` | Cluster, log group, execution role, task definition, service | Private subnets, task security group, target group, ECR URL |

### Remote state

The state is stored in S3:

- Encrypted at rest (`encrypt = true`).
- Native S3 state locking (`use_lockfile = true`), so two runs can never change the state at once.
- Separate state keys for the main infrastructure and the bootstrap.

**Reproduction note:** the backend in `infra/providers.tf` points at my own bucket. To reproduce this, create your own bucket and update the backend first.

### Key decisions

- **Default tags:** every resource is tagged with `project`, `environment` and `managedby = Terraform`.
- **DRY:** subnets are generated from one map with `for_each` and `cidrsubnet()`; shared names and the container port live in `locals`.
- **Pinned TLS policy:** the HTTPS listener only allows TLS 1.2 and 1.3 (`ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09`).
- **Safe rollouts:** two tasks across two availability zones, with a deployment circuit breaker that rolls back automatically if new tasks fail.
- **No default image tag:** `ecr_image_tag` must always be passed in. Forgetting it causes an error, instead of silently rolling production back to an old image.
- **Owned vs looked up:** resources Terraform manages are `resource`s (the ECR repository and DNS record were adopted with `import` blocks). The hosted zone and certificate are managed elsewhere, so they're read with `data` sources.

### Migration steps

1. Built a parallel stack in a new VPC, leaving the console-built stack serving users.
2. Refactored it into modules with `moved` blocks, proven safe by a plan of `0 to add, 0 to change, 0 to destroy`.
3. Tested the new load balancer with `curl --resolve` before touching DNS: health, security headers, the HTTPS redirect, and an outbound check through the NAT gateway.
4. Imported the existing DNS record and pointed it at the new load balancer.
5. Kept the old stack as a rollback until its traffic had drained, then removed it.

## Docker and Container Security

The app is packaged with a multi-stage `dockerfile`: one stage installs the dependencies, and a clean runtime stage receives only what the app needs.

Container security measures:

- **Non-root user:** the app runs as a dedicated user (UID 10001) with no login shell.
- **Pinned base image:** `python:3.12-slim` is pinned by digest, so every build starts from the same image.
- **OS security updates at build time:** the runtime stage applies Debian's security updates, so fixes released after the base image was built still make it in.
- **Small image:** the multi-stage build and slim base cut the image from 437 MB to 53 MB, which means less to scan, pull and attack.
- **Only what the app needs:** the runtime stage copies just `main.py`, `index.html` and `static/`. `.dockerignore` keeps secrets (`.env`, `*.pem`), Terraform state and CI files out of the build entirely.
- **Scanned before push:** every new image is scanned with Grype in the pipeline, and fixable High or Critical vulnerabilities block it from reaching ECR.
- **Tested before push:** every new image is started on the pipeline runner and must return 200 from `/health` before it's scanned or pushed.

## CI/CD with GitHub Actions

Two workflows: one checks pull requests, the other ships `main`.

### Pull request checks (`pr-checks.yml`)

Runs on pull requests that change `infra/`, using the **read-only plan role**:

`fmt` → `validate` → `tflint` → look up the live image tag → `terraform plan`

The saved plan is printed in the job summary, so a reviewer sees exactly what would change before merging. The plan uses the image tag that's live right now, so it only shows real changes.

### Deploy pipeline (`deploy.yml`)

Runs on merges to `main` that touch the app, the dockerfile, `infra/` or the workflow, and on demand with **Run workflow**.

```mermaid
flowchart LR
  subgraph build
    A["Tag = Git SHA"] --> B{"Already in ECR?"}
    B -- no --> C["Build"] --> D["Test /health"] --> E["Grype scan"] --> F["Push"]
    B -- yes --> G["Skip, reuse image"]
  end
  subgraph deploy
    H["terraform plan"] --> I["apply"] --> J["Wait for stable"] --> K["Check live image = new tag"]
  end
  subgraph smoke["smoke-test"]
    L["/health = 200"] --> M["All 6 headers present"]
  end
  build --> deploy --> smoke
```

| Job | What it does | Fails when |
|---|---|---|
| **build** | Tags the image with the short Git SHA, builds it, tests `/health`, scans it, pushes it. Skips all of this if that tag is already in ECR, so re-runs are safe | The container doesn't return 200, or Grype finds a fixable High/Critical vulnerability |
| **deploy** | Plans with the tag from the build job, shows the plan, applies that exact plan, waits for ECS to stabilise, checks the new image is the one running | Terraform fails, the rollout doesn't settle, or ECS rolled back |
| **smoke-test** | Calls the live site from outside AWS: `/health` with retries, and all six security headers | Any check fails |

Design choices:

- **Build once, deploy that artefact:** the image tag is worked out once and passed from job to job. Nobody types it.
- **Plan, then apply that plan:** what's shown in the summary is exactly what gets applied.
- **One deploy at a time:** the deploy job has a concurrency group with `cancel-in-progress: false`, so deploys queue and an apply is never interrupted halfway.
- **Green means live:** Terraform finishing doesn't prove the new version is serving, so the pipeline checks.
- **Gate on what's actionable:** the scan fails only on vulnerabilities that have a fix, so a red pipeline always means there's something to do.

### Destroy workflow (`destroy.yml`)

Tears down the parts of the stack that cost money by the hour, so the environment can be brought down and back up entirely from GitHub Actions.

- **Manual only:** triggered by **Run workflow**, never by a push or merge.
- **Typed confirmation:** the run asks for `destroy-headercheck`. Anything else stops the job before it logs in to AWS.
- **Runs from `main` only**, with the deploy role.
- **Same concurrency group as the deploy job,** so a destroy and a deploy can never run at the same time.
- **Targeted, plan-then-apply:** a `terraform plan -destroy` limited to the network, security groups, load balancer, ECS and DNS record is saved, shown in the job summary, then applied exactly.
- **ECR safety check:** if the destroy plan ever includes the ECR repository, the run stops before applying, so the images are never lost.

| Bring it up | Take it down |
|---|---|
| **Actions → Deploy Pipeline → Run workflow** | **Actions → Destroy Infrastructure → Run workflow**, type `destroy-headercheck` |

## IAM and Security

### GitHub to AWS with OIDC

The workflows don't use AWS access keys. GitHub issues a short-lived token for each run, and AWS exchanges it for temporary credentials for one role.

There are two roles, created in `bootstrap/`:

| Role | Used by | Can |
|---|---|---|
| Plan role | Pull requests and `main` | Read infrastructure and state, and write only the state lock file. It can't change anything in AWS |
| Deploy role | `main` only | Push images, run `terraform apply`, and manage only the project's own ECS roles |

The trust policies check the exact repository and branch in the token, so a pull request can never get the deploy role, whatever its workflow file says.

### Least privilege in the app's infrastructure

- **Task roles:** the tasks have an execution role (pull images, write logs) and no task role, because the app never calls AWS APIs.
- **Security groups:** the ALB accepts 80 and 443 from anywhere; the tasks accept port 8080 only from the ALB's security group.
- **Per-job permissions:** the smoke test only calls a public URL, so it gets no AWS permissions at all.

### Application security

- **Security headers:** every response sends HSTS, Content-Security-Policy, X-Frame-Options, X-Content-Type-Options, Referrer-Policy and Permissions-Policy. HeaderCheck grades its own domain **A**.
- **No inline code:** the strict Content-Security-Policy is kept strict by serving CSS and JavaScript from `static/` instead of allowing `'unsafe-inline'`. The auto-generated API docs are disabled.
- **SSRF protection:** every URL, and every redirect target, is checked against private and internal address ranges (including the cloud metadata endpoint) before it's fetched. Only ports 80 and 443 are allowed.
- **Bounded work:** 5-second timeouts, capped redirects, and only response headers are read.

## Monitoring and Health Checks

- **`/health` endpoint:** returns HTTP 200 with:

  ```json
  {"status": "ok"}
  ```

- **Load balancer health checks:** the ALB checks `/health` on every task every 30 seconds, and only sends traffic to healthy ones.
- **Deployment circuit breaker:** if new tasks keep failing their health checks during a rollout, ECS rolls back to the last working version automatically.
- **Pipeline checks:** `/health` is checked on the runner before push, and again on the live site after deploy, along with all six security headers.
- **Logs:** container logs go to CloudWatch Logs, kept for 7 days.

## Local Setup

### Prerequisites

- Git
- Python 3.12, or Docker

### 1. Clone the repository

```bash
git clone https://github.com/AbdirahimGit/ECS-HeaderCheck-Project.git
cd ECS-HeaderCheck-Project
```

### 2. Run with Python

```bash
cd app
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn main:app --port 8080
```

### Or run with Docker, as the pipeline does

```bash
docker build -f dockerfile -t headercheck:local .
docker run --rm -p 8080:8080 headercheck:local
```

### 3. Check it's running

```bash
curl -i http://localhost:8080/health
```

Then open http://localhost:8080 to check a site.

## Reproducing the AWS Infrastructure

The infrastructure can be recreated with your own AWS account and domain.

Before running Terraform:

1. Configure the AWS CLI with an account that can create the resources.
2. Create an S3 bucket for Terraform state, and update the backend in `infra/providers.tf` and `bootstrap/providers.tf`.
3. Request an ACM certificate for your domain, and have a public Route 53 hosted zone for it.
4. Update the domain names in `infra/data.tf` and `infra/dns.tf`.

### 1. Bootstrap the pipeline identity

```bash
cd bootstrap
terraform init
terraform apply
```

This creates the OIDC provider and the plan and deploy roles. The trust policies must match **your** repository: GitHub's token identifies it by owner and repository IDs as well as names. Save the two role ARNs as the GitHub repository variables `AWS_PLAN_ROLE_ARN` and `AWS_DEPLOY_ROLE_ARN`.

### 2. Deploy

Push to `main`, or run **Actions → Deploy Pipeline → Run workflow**. The first run creates everything.

To plan locally instead:

```bash
cd infra
terraform init
terraform plan -var="ecr_image_tag=<an image tag in your ECR>"
```

Always review the plan before applying anything.

## Running Costs

The hourly costs come from the NAT gateway, the load balancer and the two Fargate tasks. ECR storage, the state bucket, the IAM roles and the hosted zone cost very little.

When the service isn't needed, I tear down the hourly parts with the [destroy workflow](#destroy-workflow-destroyyml), keeping the ECR repository and its images. Rebuilding is one click: **Actions → Deploy Pipeline → Run workflow**.

Both directions have been tested end to end: the full stack was destroyed from the pipeline and rebuilt from nothing, finishing with a green smoke test.

**Measured with AWS Cost Explorer:**

| State | Approx. cost |
|---|---|
| Running 24/7 | ~$2.90/day, about $86/month. The NAT gateway is the largest single cost (~42%), then Fargate and the load balancer |
| Torn down (ECR, state bucket, hosted zone only) | under $1/month |

During the migration from ClickOps, both stacks ran in parallel for a few days, which roughly doubled the daily cost (two NAT gateways and two load balancers) until the old stack was removed.

## Challenges and Solutions

| Challenge | Solution |
|---|---|
| Moving a live, console-built stack to Terraform | Built a parallel stack, refactored with `moved` blocks, tested with `curl --resolve`, then imported and switched the DNS record. No downtime. |
| Health checks green, but the security headers missing ([#38](https://github.com/AbdirahimGit/ECS-HeaderCheck-Project/issues/38)) | A hand-picked image tag had deployed an old image. Every image is now tagged with its Git SHA, and the tag is passed through the pipeline, never typed. |
| OIDC login denied ([#49](https://github.com/AbdirahimGit/ECS-HeaderCheck-Project/issues/49)) | GitHub's token identifies the repository by owner and repo IDs as well as names. Fixed by matching the exact `sub` claim in the trust policy. |
| Pull requests needing AWS access without the power to deploy | Split into a read-only plan role and a `main`-only deploy role. |
| Plan role denied on certificate look-ups | Added only the read permissions the plan needed, in a separate bootstrap change. |
| Re-runs failing on the immutable registry | The build checks whether the tag already exists and reuses the image, so the same commit can be re-run safely. |
| Grype blocked fixable High CVEs in the base image ([#59](https://github.com/AbdirahimGit/ECS-HeaderCheck-Project/issues/59)) | Updated the pinned base image. Testing the rebuild locally caught that it had also pulled an incompatible version of an unpinned transitive dependency, which made every request return 500. Pinned it, and added an automatic `/health` test before push. |
| Same image passed the scan one day and failed the next ([#62](https://github.com/AbdirahimGit/ECS-HeaderCheck-Project/issues/62)) | New OpenSSL CVEs were published overnight, and the upstream image hadn't been rebuilt. OS security updates are now applied at build time. |
| A "successful" deploy that might not be live | The pipeline waits for ECS to stabilise, fails if it rolled back, and smoke-tests the live site. |
| Rebuilding after a destroy failed at plan: "Cannot import non-existent remote object" ([#68](https://github.com/AbdirahimGit/ECS-HeaderCheck-Project/issues/68)) | A one-time `import` block from the DNS cutover had been left in the code. Once the record was destroyed, Terraform tried to adopt a record that no longer existed. Removed the leftover import blocks and proved a full rebuild from nothing. |

## Project Status

**Complete:**

- Terraform infrastructure, migrated from the console without downtime
- Pull request checks with a read-only role
- Automated build, scan, deploy and verification on every merge to `main`
- A manual destroy workflow with a typed confirmation, and a tested rebuild from nothing

**Next:**

- Remove `pip` from the runtime image
- Dependabot for the base image and Python packages
- Remove the `Server: uvicorn` header
- A container health check in the task definition

## Conclusion

HeaderCheck brings together Terraform, Docker, ECS Fargate, GitHub Actions and AWS IAM into one repeatable path from a merged pull request to a verified, live release, with security checks at every stage rather than only at the end.