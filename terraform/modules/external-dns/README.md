# terraform/modules/external-dns

IRSA role for [external-dns](https://github.com/kubernetes-sigs/external-dns),
which creates Route 53 records for Ingress hostnames (`argocd/apps/external-dns.yaml`).

- Trusts only `system:serviceaccount:<namespace>:<service_account>` on this
  cluster's OIDC provider (defaults: `external-dns` / `external-dns`).
- May change records only in `hosted_zone_ids`; listing zones and records is
  allowed account-wide, as external-dns needs to find its zones.

Output `role_arn` goes into the ServiceAccount annotation in the Argo CD app.
