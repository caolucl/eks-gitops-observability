# Stage 9: Argo CD bootstrap.
#
# Terraform does two Kubernetes things here:
#   1. installs Argo CD from its Helm chart (helm_release.argocd)
#   2. creates the root Application (helm_release.argocd_root_app), which
#      syncs every Application in argocd/apps/ -- including argocd/apps/argocd.yaml,
#      through which Argo CD then manages its own chart and values from Git
#
# After the first apply, Argo CD owns itself: change terraform/envs/dev/argocd-values.yaml
# or the chart version in argocd/apps/argocd.yaml, commit, and Argo CD rolls it
# out. That's why helm_release.argocd ignores all changes -- otherwise
# Terraform and Argo CD would fight over the same objects.
#
# The helm provider and local.raw_chart are in providers.tf; the destroy-time
# cleanup of what Argo CD's apps create in AWS is in destroy-cleanup.tf.

resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version # keep in step with argocd/apps/argocd.yaml
  namespace        = "argocd"
  create_namespace = true

  # The same values file argocd/apps/argocd.yaml uses, so the first install
  # and every later Argo CD-driven sync render identical manifests.
  values = [file("${path.module}/argocd-values.yaml")]

  wait    = true
  timeout = 600

  lifecycle {
    # Install once; from then on Argo CD manages its own release.
    ignore_changes = all
  }

  # Nodes (and their IAM/CNI policies) must exist before any pod can start.
  # module.vpc too: on destroy, this must be removed before the NAT gateway
  # and routes. Without them the controllers (Karpenter, the AWS Load Balancer
  # Controller) can't reach AWS, so their finalizers never finish and destroy
  # hangs. module.eks alone doesn't give that order: the cluster only needs
  # the subnets, not the NAT gateway.
  # aws_acm_certificate_validation: the shared ALB (created by Argo CD's apps)
  # uses that certificate, so on destroy everything in-cluster -- and with it
  # the ALB -- must be gone before Terraform deletes the certificate.
  # module.loki_storage: Loki's bucket and role exist before Loki starts, and
  # on destroy the bucket outlives Argo CD.
  depends_on = [module.eks, module.vpc, aws_acm_certificate_validation.wildcard, module.loki_storage]
}

# The root "app of apps", read from argocd/root-app.yaml so that file stays
# the single definition.
resource "helm_release" "argocd_root_app" {
  name      = "argocd-root-app"
  chart     = local.raw_chart
  namespace = "argocd"

  values = [yamlencode({
    manifests = [yamldecode(file("${path.module}/../../../argocd/root-app.yaml"))]
  })]

  # On destroy, helm waits until the Application is really gone, i.e. its
  # finalizer has removed the child Applications.
  wait    = true
  timeout = 600

  depends_on = [helm_release.argocd]
}
