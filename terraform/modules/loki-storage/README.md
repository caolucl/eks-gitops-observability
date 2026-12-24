# terraform/modules/loki-storage

S3 bucket and IRSA role for [Loki](https://grafana.com/docs/loki/latest/)
(`argocd/apps/loki.yaml`).

- Bucket `<cluster_name>-loki-<account id>`: public access blocked, encrypted
  (SSE-S3), incomplete uploads cleaned up after a day. Retention is Loki's job
  (its compactor), so there's no expiry rule.
- `force_destroy` (default `true`): `terraform destroy` empties and deletes the
  bucket, logs included. Set it to `false` to keep logs across rebuilds;
  destroy then fails on the bucket until you empty it yourself.
- The role trusts only `system:serviceaccount:<namespace>:<service_account>`
  on this cluster's OIDC provider (defaults: `monitoring` / `loki`), and may
  only list, read, write and delete objects in this bucket.

Outputs `bucket_name` and `role_arn` go into the Argo CD app's Helm values.
