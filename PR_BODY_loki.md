## Summary

Adds centralised logging: **Loki** stores and queries logs, **Grafana Alloy** collects them from every pod, and Grafana gets Loki as a data source.

## Changes

**`argocd/apps/loki.yaml` (new)**: Loki 3.7, chart `loki` 22.6.0
- Uses the community chart from `https://grafana-community.github.io/helm-charts`. Grafana moved the open-source Loki chart there in March 2026.
- **Monolithic** mode: one pod, filesystem storage on a 10Gi `gp3` volume, 7-day retention (enforced by the compactor), single tenant (`auth_enabled: false`).
- Turned off to fit the cluster: the memcached chunk and result caches (several GB of memory reserved by default), the gateway, the canary DaemonSet and the chart tests.
- With one replica the chart creates no PodDisruptionBudget, so Loki can't block Karpenter draining a node during `terraform destroy`.

**`argocd/apps/alloy.yaml` (new)**: Grafana Alloy 1.23, chart `alloy` 1.17.0
- One **Deployment** pod reads every pod's logs through the Kubernetes API (`loki.source.kubernetes`). A DaemonSet would use one pod slot per node, and the t3.small nodes only allow 11 pods each.
- Labels on each log line: `namespace`, `pod`, `container`, `app`, `node`.
- Also ships Kubernetes events (scheduling, image pulls, restarts) as `job="integrations/kubernetes/eventhandler"`.
- Alloy replaces Promtail, which Grafana deprecated.

**`argocd/apps/prometheus.yaml`**
- `grafana.additionalDataSources` adds **Loki** (`uid: loki`, `http://loki.monitoring.svc.cluster.local:3100`).

## Checked before submitting

- [x] Loki values pass the chart's own `values.schema.json` at `loki-22.6.0`, merged with its defaults.
- [x] The Alloy config loads with `alloy` v1.23.0. Every component's arguments are accepted; the only errors were "no in-cluster configuration", as expected outside Kubernetes.
- [x] All Argo CD app files, including inline Helm values, parse as YAML.

## After merging

```bash
kubectl get app loki alloy -n argocd                         # Synced / Healthy
kubectl get pods -n monitoring -l app.kubernetes.io/name=loki
kubectl get pods -n monitoring -l app.kubernetes.io/name=alloy
kubectl get pvc -n monitoring                                # storage-loki-0 Bound (gp3)
```

Then in Grafana: **Explore → Loki**, and try:

```
{namespace="default", app="demo-app"}
{job="integrations/kubernetes/eventhandler"} |= "Failed"
```

Grafana restarts once to load the new data source.

## Things to know

- **Capacity:** this adds 2 pods (Loki, Alloy) and requests about 150m CPU and 384Mi memory. Karpenter adds a node if the managed nodes are full.
- **Storage:** logs live on one EBS volume. Losing it loses the logs, which is acceptable for dev. For production, switch to S3 (bucket and IRSA role in Terraform) and the SimpleScalable or Distributed mode.
- **Destroy:** the 10Gi volume follows the `gp3` class (reclaim `Delete`), so it goes with the PVC. It doesn't block `terraform destroy`; check for leftover volumes afterwards, as usual.
