# k8s-zero-downtime-app

[![CI/CD](https://github.com/ratliffjr-dev/k8s-zero-downtime-app/actions/workflows/ci-cd.yml/badge.svg)](https://github.com/ratliffjr-dev/k8s-zero-downtime-app/actions/workflows/ci-cd.yml)

A two-tier web app (nginx frontend + Flask API) containerized with Docker and deployed to Kubernetes with **zero-downtime rolling updates**, self-healing health probes, and config and secrets kept out of the images. A GitHub Actions pipeline lints, tests, scans, ships and verifies it on every push.

The problem this solves: an app running on a single server goes down whenever that server does, and every deploy means downtime. Here, the same app runs as replicated pods that Kubernetes restarts on failure and replaces one at a time on deploy. A load test confirms that no requests are dropped during a full rolling restart.

![The app running on Kubernetes](docs/screenshots/app-k8s.png)

---

## Architecture

```mermaid
flowchart LR
    user([Browser]) -->|:30080| svcF[frontend-service<br/>NodePort]
    subgraph cluster [Kubernetes cluster · namespace k8s-app]
        svcF --> fe1[frontend pod]
        svcF --> fe2[frontend pod]
        svcF --> fe3[frontend pod]
        fe1 & fe2 & fe3 -->|/api/*| svcB[backend-service<br/>ClusterIP :5000]
        svcB --> be[backend pod<br/>Flask + gunicorn]
        cm[(ConfigMap<br/>app-config)] -.env.-> fe1 & be
        sec[(Secret<br/>backend-secret)] -.env.-> be
    end
```

| Component | Image | Replicas | Exposed as |
|---|---|---|---|
| Frontend: static page + reverse proxy to the API | `nginx-unprivileged:1.27-alpine` | 3 | NodePort `30080` |
| Backend: JSON API (`/api/info`, `/healthz`, `/readyz`, Prometheus `/metrics`) | `python:3.12-slim` + gunicorn | 1 | ClusterIP `backend-service:5000` (internal only) |

**Tech stack:** Docker · Docker Compose · Kubernetes (kind) · Kustomize · nginx · Python/Flask · gunicorn · pytest · GitHub Actions · Trivy · hadolint · ruff · Make

---

## Key decisions

**Zero-downtime rollouts.** Each Deployment uses `maxSurge: 1` and `maxUnavailable: 0`, so a new pod has to pass its readiness probe before an old one is removed. A `preStop` sleep gives the Service time to stop routing to a terminating pod before it shuts down, and gunicorn exits gracefully within the termination window.

**Separate liveness and readiness probes.** `/healthz` only checks that the process is alive; a failure there means Kubernetes restarts the pod. `/readyz` checks that the required config (the API key) is present; a failure there takes the pod out of the Service without restarting it. A misconfigured pod never receives traffic, and it doesn't get stuck in a restart loop either.

**Config and secrets live outside the images.** The same images run in Compose and Kubernetes. Settings come from a ConfigMap, and the API key comes from a Secret that Kustomize generates from a git-ignored `secret.env`, so no secret is ever committed. The Secret's name includes a content hash, so changing the key automatically triggers a rolling update.

**The frontend proxies to the backend by service name.** The browser only talks to nginx, and nginx forwards `/api/*` to `http://backend-service:5000`. That avoids CORS and keeps the backend internal-only (ClusterIP). The backend address is set when the container starts, so one image works everywhere.

**Hardened containers.** Both run as non-root users, drop all Linux capabilities, block privilege escalation, and use the runtime's default seccomp profile. Resource requests and limits are set (limit `100m` CPU / `128Mi` memory).

**Versioned images, never `latest`.** Images are tagged `v1.0.0` and so on, and Kustomize's `images:` block is the single place a version gets bumped.

**Known tradeoff:** the request counter lives in memory, so the backend runs as a single replica, and the count resets when its pod is replaced. Scaling the backend horizontally would mean moving the counter into Redis. That's listed under next steps.

---

## CI/CD pipeline

Every push runs [`.github/workflows/ci-cd.yml`](.github/workflows/ci-cd.yml). Each stage only runs if the one before it passed.

```mermaid
flowchart LR
    push([push / PR]) --> lint[Lint<br/>ruff · hadolint · kubeconform]
    lint --> test[Test<br/>pytest · coverage ≥ 90%]
    test --> build[Build & scan<br/>buildx · Trivy]
    build -->|main only| pushimg[Push to Docker Hub<br/>v1.0.RUN + sha tags]
    pushimg --> deploy[Deploy<br/>ephemeral 3-node kind cluster]
    deploy --> verify[Verify<br/>smoke test · zero-downtime test]
```

| Stage | What it checks | Fails the build when |
|---|---|---|
| **Lint** | Python style and bugs (ruff), Dockerfile best practices (hadolint), Kubernetes manifests against the API schema (kustomize + kubeconform) | any rule is violated or a manifest is invalid |
| **Test** | Unit tests with coverage | a test fails or coverage drops below 90% |
| **Build & scan** | Builds both images with layer caching, then scans them for known vulnerabilities (Trivy) | a fixable CRITICAL CVE is found |
| **Push** *(main only)* | Tags each image `v1.0.<run number>` and `sha-<commit>`, then pushes it | login or push fails |
| **Deploy & verify** *(main only)* | Spins up a real 3-node Kubernetes cluster inside the runner, deploys the images that were just pushed, then runs the smoke test and the zero-downtime test | a rollout doesn't finish, the app doesn't answer, or **any** request fails during a rolling restart |

**Pull requests** run lint, test and build & scan, but never push or deploy. A newer push to the same PR cancels the older run.

**Every deploy is recorded** under the repo's *Deployments* (`kind-ephemeral` environment), and each run's summary shows the coverage, the pushed tags and the zero-downtime numbers.

**Why an ephemeral cluster:** GitHub's runners can't reach a cluster on a laptop, and a cloud cluster costs money. A throwaway kind cluster inside the runner deploys the *real* images to *real* Kubernetes on every push, for $0. Pointing the same pipeline at a long-lived cluster would mean replacing the "Create cluster" step with credentials for that cluster, or switching to GitOps (Argo CD watching this repo).

### Security in a public repo

- **No credentials in code or logs.** The Docker Hub token lives in GitHub Secrets and is masked in logs. The Docker Hub username is a repo *variable*, since it's already public in the image names.
- **Pull requests from forks can't read secrets.** The workflow uses `pull_request`, never `pull_request_target`, and PRs never push or deploy.
- **Least privilege:** the workflow token is read-only (`permissions: contents: read`).
- **The app's API key is generated per run** (`openssl rand`), never stored or printed. Locally it lives in the git-ignored `k8s/secret.env`.
- **Pinned tool versions** (Trivy, kubeconform, actions by major version), so a run is reproducible.

### Set it up on a fork

1. Docker Hub → Account settings → **Personal access tokens** → create a **Read & Write** token.
2. GitHub repo → Settings → Secrets and variables → Actions:
   - **Secrets** tab: `DOCKERHUB_TOKEN` = the token
   - **Variables** tab: `DOCKERHUB_USERNAME` = your Docker Hub username
3. Push to `main`. Check the Actions tab.

---

## Results

Measured on a local 3-node kind cluster (1 control plane, 2 workers).

| Check | Result |
|---|---|
| **Zero-downtime rollout** | **544 / 544 requests succeeded, 0 failed**, while every frontend and backend pod was restarted (`make zero-downtime`) |
| **Self-healing** | Deleted a frontend pod and was back to 3/3 ready replicas in **6.6 seconds** |
| **Deployment** | 3/3 frontend + 1/1 backend pods `Running` with 0 restarts, spread across both worker nodes |
| **Unit tests** | 8/8 passing, **100% coverage** (`make test`) |
| **CI/CD pipeline** | Push to verified deploy in **3m 28s**: lint, test, scan, push, deploy to a fresh 3-node cluster, smoke test, zero-downtime test |
| **Zero downtime, in CI** | **267 / 267 requests OK, 0 failed** during a rolling restart, on every deploy |
| **Security gate** | Blocked a release with 3 fixable CRITICAL CVEs before it reached Docker Hub ([details](#security-gate-in-action)) |
| **Images** | [`eazayydev/k8s-app-frontend:v1.0.0`](https://hub.docker.com/r/eazayydev/k8s-app-frontend) · [`eazayydev/k8s-app-backend:v1.0.0`](https://hub.docker.com/r/eazayydev/k8s-app-backend) |

<table>
<tr>
<td><b>CI/CD run: every stage green</b><br><img src="docs/screenshots/ci-green.png" alt="GitHub Actions run with lint, test, build and scan, and deploy and verify all passing"></td>
</tr>
<tr>
<td><b>Rolling restart under load</b><br><img src="docs/screenshots/zero-downtime.png" alt="544 of 544 requests OK during a rolling restart"></td>
</tr>
<tr>
<td><b>Self-healing: pod deleted, replacement ready</b><br><img src="docs/screenshots/self-healing.png" alt="Frontend pod deleted and replaced in 6.6 seconds"></td>
</tr>
<tr>
<td><b>Pods and services</b><br><img src="docs/screenshots/pods.png" alt="kubectl get pods,svc"></td>
</tr>
<tr>
<td><b>Same images under Docker Compose</b><br><img src="docs/screenshots/app.png" alt="App running locally under Docker Compose"></td>
</tr>
</table>

### Security gate in action

The first time the pipeline ran, Trivy scanned the frontend image and **stopped the release**. Nothing was pushed or deployed. This is the actual output from that run:

```
k8s-app-frontend:ci (alpine 3.21.3)
===================================
Total: 3 (CRITICAL: 3)

│   Library   │  Vulnerability  │ Severity │ Status │ Installed Version │ Fixed Version │                  Title                   │
│ brotli-libs │ CVE-2026-111497 │ CRITICAL │ fixed  │ 1.1.0-r2          │ 1.1.1-r0      │ brotli: Out-of-Bounds Write in Decoder   │
│ libcrypto3  │ CVE-2026-31789  │ CRITICAL │ fixed  │ 3.3.3-r0          │ 3.3.7-r0      │ openssl: Heap buffer overflow (X.509)    │
│ libssl3     │ CVE-2026-31789  │ CRITICAL │ fixed  │ 3.3.3-r0          │ 3.3.7-r0      │ openssl: Heap buffer overflow (X.509)    │

##[error]Process completed with exit code 1.
```

The fix was to patch OS packages at build time (`apk upgrade` in the frontend Dockerfile). The next run scanned clean and shipped.

---

## Run it

### Prerequisites

Docker Engine with the buildx and compose plugins, [kind](https://kind.sigs.k8s.io/), kubectl, make, and a Docker Hub account. Tested on Ubuntu 26.04:

```bash
# Docker Engine from Docker's apt repo: https://docs.docker.com/engine/install/ubuntu/
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin make
sudo usermod -aG docker $USER                      # log out/in after
sudo snap install kubectl --classic
curl -Lo kind https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-amd64
chmod +x kind && sudo mv kind /usr/local/bin/kind
```

### 1. Run it locally with Docker Compose

```bash
make up            # builds both images and starts them
# open http://localhost:8080
make down
```

### 2. Build and push versioned images

```bash
docker login
make push DOCKERHUB_USER=ratliffjr-dev          # builds and pushes :v1.0.0 for both images
make set-image DOCKERHUB_USER=ratliffjr-dev     # points k8s/kustomization.yaml at your images
```

### 3. Deploy to Kubernetes

```bash
make cluster                            # 3-node kind cluster (1 control plane, 2 workers)
make secret                             # creates k8s/secret.env, then edit API_KEY in it
make deploy                             # kubectl apply -k k8s/ and wait for rollouts
make status                             # pods and services
# open http://localhost:30080
```

### 4. Prove it

```bash
make lint && make test                                       # same checks CI runs
```


```bash
./scripts/smoke-test.sh                                      # end-to-end check
kubectl -n k8s-app delete pod -l app.kubernetes.io/name=frontend --wait=false \
  && kubectl -n k8s-app get pods -w                          # watch self-healing
make zero-downtime                                           # rolling restart under load
```

### 5. Clean up

```bash
make clean        # deletes the kind cluster
```

---

## Project structure

```
├── backend/                 Flask API, Dockerfile, unit tests
├── frontend/                nginx config template, static page, Dockerfile
├── docker-compose.yml       local two-container test
├── k8s/                     namespace, ConfigMap, Deployments, Services, kustomization
│   └── secret.env.example   copy to secret.env (git-ignored)
├── kind/cluster.yaml        local multi-node cluster with port mapping
├── scripts/                 smoke test + zero-downtime load test (both run in CI)
├── .github/workflows/       CI/CD pipeline
├── ruff.toml                Python lint rules
├── docs/screenshots/        evidence for the Results section
└── Makefile                 one-command build, push, deploy, test
```

---

## Problems I hit and how I fixed them

| Problem | Cause | Fix |
|---|---|---|
| The request counter jumped around between refreshes | gunicorn with 2 workers meant 2 processes, each with its own in-memory counter | Switched to 1 worker × 8 threads so every request shares one counter. The real fix for scaling is Redis (see next steps). |
| nginx variables like `$host` could get wiped at startup | The nginx image fills environment variables into the config template, and that can clobber nginx's own `$variables` | Set `NGINX_ENVSUBST_FILTER=BACKEND_URL` so only that one variable is filled in |
| A real secret could end up in git | A plain `secret.yaml` with the key in it is easy to commit by accident | Kustomize `secretGenerator` builds the Secret from a git-ignored `secret.env`. Only `secret.env.example` is committed. |
| The frontend could reach the backend in Compose but not in Kubernetes | The backend's address is different in each environment (`backend` vs `backend-service`) | The address is set when the container starts, from Compose's environment or the ConfigMap, instead of being baked into the image |
| **The pipeline blocked the first release:** Trivy found 3 fixable CRITICAL CVEs (brotli, OpenSSL) in the frontend image | The pinned `nginx-unprivileged` base image lagged behind Alpine security patches | The frontend image now runs `apk upgrade` at build time, and the scan stays a hard gate, so a vulnerable image cannot reach Docker Hub or the cluster ([scan output](#security-gate-in-action)) |
| The first CI deploy failed its smoke test with a **502** | The cluster nodes were still starting, and the test fired in the same second the backend became ready, before Kubernetes had routed traffic to it | The pipeline now waits for all nodes to be Ready, and the smoke test retries for up to ~30s, so it judges the deploy, not a startup race |
| Docker builds failed with `docker-credential-desktop: executable file not found` | After Docker Desktop was removed, `~/.docker/config.json` still pointed at its credential helper | Removed the `credsStore` entry so the Docker Engine uses its default credential storage |
| `docker push` was denied | The image was tagged with the wrong Docker Hub namespace | Made the namespace a single Makefile variable (`DOCKERHUB_USER`) used by both `push` and `set-image`, so tags and manifests always match |

---

## Next steps

- **Ingress + TLS** instead of NodePort (ingress-nginx + cert-manager)
- **HorizontalPodAutoscaler** on the frontend, driven by CPU
- **Redis** for the counter so the backend can scale past 1 replica
- **Helm chart** for parameterized installs across environments
- **GitOps:** Argo CD syncing this repo to a long-lived cluster, with the pipeline only building and tagging
- **Rollback job:** a manual workflow that re-deploys a previous `v1.0.N` tag
- **Observability:** the backend exposes Prometheus metrics (request rate, status codes, latency histogram) at `/metrics`. [`aws-observability-stack`](https://github.com/ratliffjr-dev/aws-observability-stack) scrapes them with Prometheus, graphs them in Grafana, and alerts on them through Alertmanager and SNS.
