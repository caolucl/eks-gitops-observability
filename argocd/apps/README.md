# argocd/apps

ArgoCD Application manifests. Apply order doesn't matter to ArgoCD, but
roughly: Postgres and demo-app (Stage 4), then Prometheus (Stage 5), then
the Grafana dashboards (Stage 6), then Karpenter (Stage 7), then the AWS
Load Balancer Controller (Stage 8).

| Application               | Source                                   | Namespace    | Stage |
|---------------------------|------------------------------------------|--------------|-------|
| `postgres.yaml`           | upstream Bitnami chart + inline values    | `default`    | 4     |
| `demo-app.yaml`           | `helm/demo-app` in this repo              | `default`    | 4     |
| `prometheus.yaml`         | upstream `kube-prometheus-stack`          | `monitoring` | 5     |
| `grafana.yaml`            | `helm/grafana-dashboards` in this repo    | `monitoring` | 6     |
| `karpenter.yaml`          | `public.ecr.aws/karpenter` OCI chart      | `kube-system`| 7     |
| `karpenter-nodepool.yaml` | `karpenter/` in this repo (NodePool + EC2NodeClass) | `kube-system` | 7 |
| `prometheus-adapter.yaml` | upstream `prometheus-adapter` chart       | `monitoring` | 7     |
| `aws-load-balancer-controller.yaml` | upstream `aws-load-balancer-controller` chart | `kube-system` | 8 |

Grafana itself ships inside `kube-prometheus-stack` — `prometheus.yaml`
enables it and its dashboard sidecar; `grafana.yaml` only adds the custom
dashboards as ConfigMaps.

Karpenter's AWS prerequisites (IRSA role, interruption queue, discovery
tags) come from `terraform/modules/karpenter` — apply that first. The
managed node group stays as baseline capacity; Karpenter adds nodes for
workload bursts within the `NodePool`'s `limits.cpu`.

The AWS Load Balancer Controller's IRSA role comes from
`terraform/modules/alb-controller`. Its chart creates the `alb`
IngressClass; `demo-app.yaml` turns on `ingress.enabled`, which renders an
Ingress that the controller turns into an internet-facing ALB. Because the
two Applications have no ordering, `demo-app.yaml` carries a `retry` block —
its first sync can beat the controller's admission webhook coming up.

Should also cover the rollback story (see "Open / deferred" in the top-level
README) — not just drift detection.
| `external-dns.yaml`       | upstream `external-dns` chart (Route 53 records for Ingress hosts) | `external-dns` | shared ALB |

## Shared ALB

Every Ingress (demo-app, demo-app-02, Argo CD, Grafana) carries
`alb.ingress.kubernetes.io/group.name: eks-gitops`, so the AWS Load Balancer
Controller builds **one** ALB for all of them, with HTTPS on 443 and a
redirect from 80. Each service has its own hostname under `demo.luccao.online`:

| Host | Service | Access |
|---|---|---|
| `demo-app.demo.luccao.online` | demo-app | public |
| `demo-app-02.demo.luccao.online` | demo-app-02 | public |
| `argocd.demo.luccao.online` | Argo CD | public (add a `source-ip` condition to restrict) |
| `grafana.demo.luccao.online` | Grafana | `1.2.3.4/32` only (`conditions.prometheus-grafana`) |

`demo.luccao.online` is its own Route 53 zone (`terraform/global/dns`),
delegated from GoDaddy with NS records. The wildcard certificate
(`*.demo.luccao.online`) and external-dns's IAM role come from Terraform
(`terraform/envs/dev/dns.tf`). The controller finds the certificate by
hostname, and external-dns creates the records. `scheme` and `ssl-redirect`
must be identical on every Ingress in the group, or the controller stops
updating the whole group.
