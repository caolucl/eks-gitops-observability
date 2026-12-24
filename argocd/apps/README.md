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

Two ALBs serve everything, each over HTTPS with a redirect from port 80. The
AWS Load Balancer Controller builds one ALB per `alb.ingress.kubernetes.io/group.name`:

| Host | Service | ALB group | Access |
|---|---|---|---|
| `demo-app.demo.luccao.online` | demo-app | `eks-gitops` | public |
| `demo-app-02.demo.luccao.online` | demo-app-02 | `eks-gitops` | public |
| `argocd.demo.luccao.online` | Argo CD | `eks-gitops`, behind CloudFront | public through CloudFront; the ALB host `argocd-origin.` requires CloudFront's header |
| `grafana.demo.luccao.online` | Grafana | `eks-gitops-monitoring` | `1.2.3.4/32` only (`inbound-cidrs`) |

Grafana has its own ALB so its ports aren't shared with anything public:
`inbound-cidrs` then restricts the whole ALB at its security group, and other
IPs can't connect at all. On the shared `eks-gitops` ALB the same annotation
would apply to every service on that port.

`demo.luccao.online` is its own Route 53 zone (`terraform/global/dns`),
delegated from GoDaddy with NS records. The wildcard certificate
(`*.demo.luccao.online`) and external-dns's IAM role come from Terraform
(`terraform/envs/dev/dns.tf`); both ALBs find the certificate by hostname, and
external-dns creates the records. Within a group, `scheme` and `ssl-redirect`
must be identical on every Ingress, or the controller stops updating that group.

## CloudFront in front of Argo CD

`argocd.demo.luccao.online` points at a CloudFront distribution
(`terraform/envs/dev/cloudfront.tf`). CloudFront forwards to the shared ALB at
`argocd-origin.demo.luccao.online`, adding an `X-Origin-Verify` header; Argo
CD's ALB rule requires that header, so requests that skip CloudFront get a 404.
Nothing is cached.

The hostnames and the header live in one place,
`terraform/envs/dev/argocd-values.yaml` (`global.domain`,
`server.ingress.hostname` and the `conditions.argocd-server` annotation).
Terraform reads them from there, so after changing any of them, push (Argo CD
updates the Ingress) and run `terraform apply` (CloudFront follows).

The header value is in Git. Anyone who can read this repo can send it and skip
CloudFront, so it keeps out scanners rather than a determined visitor.

**Switching a cluster built before CloudFront.** external-dns owns the old
`argocd.` record and would delete one Terraform writes over it. So:

1. Push. Argo CD moves its Ingress to `argocd-origin.`; external-dns removes
   `argocd.` and creates `argocd-origin.` (about a minute).
2. `terraform apply` in `terraform/envs/dev`: CloudFront, then `argocd.` as an
   alias to it. A new distribution takes 5-10 minutes to deploy.

A fresh build needs no order: Terraform creates `argocd.`, and no Ingress
claims it.
