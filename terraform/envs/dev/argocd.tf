# Stage 9: Argo CD bootstrap.
#
# Terraform does exactly two Kubernetes things, once:
#   1. installs Argo CD from its Helm chart (helm_release.argocd)
#   2. creates the root Application (kubectl_manifest.argocd_root_app), which
#      syncs every Application in argocd/apps/ -- including argocd/apps/argocd.yaml,
#      through which Argo CD then manages its own chart and values from Git.
#
# After the first apply, Argo CD owns itself: change argocd/install/argocd-values.yaml
# or the chart version in argocd/apps/argocd.yaml, commit, and Argo CD rolls it
# out. That's why helm_release.argocd ignores all changes -- otherwise
# Terraform and Argo CD would fight over the same objects.

# Both providers authenticate with a short-lived token from `aws eks get-token`,
# as the same IAM identity that runs Terraform (the cluster creator, which EKS
# grants cluster-admin by default). Requires the AWS CLI on the machine running
# Terraform.
provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.aws_region]
    }
  }
}

# When the cluster doesn't exist (e.g. a half-finished destroy), the endpoint
# is empty and alekc/kubectl refuses to configure at all -- which blocks even a
# destroy that has no Kubernetes resources left to touch. A placeholder host
# lets it configure; nothing connects to it unless a kubectl_manifest is still
# in state.
provider "kubectl" {
  host                   = coalesce(module.eks.cluster_endpoint, "https://cluster-not-created.invalid")
  cluster_ca_certificate = try(base64decode(module.eks.cluster_certificate_authority_data), "")
  load_config_file       = false

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.aws_region]
  }
}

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

  #lifecycle {
    # Install once; from then on Argo CD manages its own release.
  #  ignore_changes = all
  #}

  # Nodes (and their IAM/CNI policies) must exist before any pod can start.
  depends_on = [module.eks]
}

resource "kubectl_manifest" "argocd_root_app" {
  yaml_body = file("${path.module}/../../../argocd/root-app.yaml")

  # On destroy, wait for the root app's finalizer to finish deleting the child
  # Applications before Terraform uninstalls Argo CD itself.
  wait = true
    depends_on = [helm_release.argocd, kubectl_manifest.gp3_storageclass]
  #depends_on = [helm_release.argocd]
}
