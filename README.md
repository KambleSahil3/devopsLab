# Backend API — Production Deployment on AWS EKS

## Career Objective

As a DevOps Engineer my objective is to design, automate, and optimize scalable, secure, and reliable cloud infrastructure and deployment pipelines. I aim to leverage my expertise in AWS, Terraform, Kubernetes, and CI/CD automation to improve operational efficiency and system resilience. I am committed to continuous learning and applying modern DevOps practices including GitOps, Infrastructure as Code, and observability to build high-performing systems that deliver real-world impact.

## Project Structure

```
├── Dockerfile
├── Jenkinsfile
├── helm/
│   └── backend/
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/
│           ├── _helpers.tpl
│           ├── deployment.yaml
│           ├── service.yaml
│           ├── ingress.yaml
│           ├── hpa.yaml
│           ├── serviceaccount.yaml
│           └── servicemonitor.yaml
└── README.md
```

---

## Architectural Decisions

### Dockerfile
| Decision | Reason |
|---|---|
| Pinned `node:24-alpine3.23` | Reproducible builds; avoids breaking changes from `latest` |
| Multi-stage build | Final image contains only production artefacts no dev tooling or source code |
| `pnpm` as package manager | Faster installs, strict dependency isolation via `--frozen-lockfile` |
| `pnpm prune --prod` in build stage | Strips devDependencies before copying `node_modules` to runtime image |
| Non-root user (`appuser`, UID 1001) | Principle of least privilege; required by most production security policies |
| `readOnlyRootFilesystem: true` | Prevents runtime writes to the container filesystem; `/tmp` mounted via `emptyDir` |

### Helm Chart (chosen over raw manifests)
- Single source of truth for all Kubernetes resources; values are environment-overridable without duplicating YAML.
- `HorizontalPodAutoscaler` (v2) scales on CPU to handle traffic spikes without manual intervention.
- `ServiceMonitor` (Prometheus Operator CRD) enables automatic scrape target registration no manual Prometheus config edits needed.
- Container port named `api-web` as required; both Service and Ingress backend reference it by name so port changes only need updating in `values.yaml`.

### CI/CD (Jenkins)
- Three AWS credentials (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_ACCOUNT_ID`) are stored as Jenkins secret strings and bound via `withCredentials` never echoed or stored in the build log.
- `aws ecr get-login-password` fetches a short-lived token and pipes it directly to `docker login` no long-lived registry password stored anywhere.
- `trivy` image scan runs before the push stage; a `HIGH` or `CRITICAL` finding fails the pipeline, preventing vulnerable images from reaching ECR.
- `helm upgrade --install --atomic` ensures a failed rollout automatically rolls back, keeping the cluster in a known-good state.
- `cleanWs()` in the `post { always }` block ensures the Jenkins workspace is wiped after every build.

### Observability
- **Prometheus + Grafana**: `ServiceMonitor` scrapes `/metrics` every 30 s. Import the standard Node.js dashboard (Grafana ID `11159`) for instant visibility.

---

## Assumptions

1. The Node.js application uses `pnpm` and compiles to `dist/` via `pnpm run build`, starting with `node dist/index.js`.
2. A Kubernetes `Secret` named `ecr-pull-secret` exists in the `production` namespace for pulling images from ECR.

---

## Setup Instructions

### Prerequisites
- `kubectl` configured against the target EKS cluster
- `helm` v3+
- `aws` CLI installed on the Jenkins agent
- Jenkins with Docker, AWS Credentials, and Kubernetes CLI plugins installed
- Trivy installed on the Jenkins agent

### 1. Create Jenkins Credentials
In Jenkins → Manage Credentials, add three **Secret text** credentials:

| ID | Value |
|---|---|
| `AWS_ACCESS_KEY_ID` | Your IAM access key ID |
| `AWS_SECRET_ACCESS_KEY` | Your IAM secret access key |
| `AWS_ACCOUNT_ID` | Your 12-digit AWS account ID |

### 2. Create the ECR repository
```bash
aws ecr create-repository --repository-name backend --region us-east-1
```

### 3. Deploy with Helm
```bash
helm upgrade --install backend ./helm/backend \
  --namespace production \
  --create-namespace \
  --set image.repository=<AWS_ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/backend \
  --set image.tag=<BUILD_NUMBER> \
  --set ingress.host=backend.example.com
```

### 4. Verify the deployment
```bash
kubectl rollout status deployment/backend -n production
kubectl get ingress -n production
```

### 5. Access Grafana
Forward the Grafana service and import dashboard ID `11159` (Node.js Application Dashboard) pointing to the `backend` service monitor.

```bash
kubectl port-forward svc/grafana 3000:80 -n monitoring
```

---

## Security Highlights

- No secrets are baked into the image or Helm chart values.
- AWS credentials are short-lived ECR tokens generated at pipeline runtime via `aws ecr get-login-password`.
- Container runs as UID 1001, non-root, with all Linux capabilities dropped.
- Read-only root filesystem with a dedicated `emptyDir` for `/tmp`.
- Image vulnerability scanning (Trivy) is a hard gate in the pipeline.
- TLS enforced at the Ingress layer with SSL redirect annotation.
