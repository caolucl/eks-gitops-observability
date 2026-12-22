# Stage 9: Argo CD bootstrap.
#
# Terraform does three Kubernetes things here:
#   1. installs Argo CD from its Helm chart (helm_release.argocd)
#   2. creates the root Application (helm_release.argocd_root_app), which
#      syncs every Application in argocd/apps/ -- including argocd/apps/argocd.yaml,
#      through which Argo CD then manages its own chart and values from Git
#   3. on `terraform destroy` only, cleans up what Argo CD's apps created in AWS
#      (terraform_data.pre_destroy_cleanup)
#
# After the first apply, Argo CD owns itself: change terraform/envs/dev/argocd-values.yaml
# or the chart version in argocd/apps/argocd.yaml, commit, and Argo CD rolls it
# out. That's why helm_release.argocd ignores all changes -- otherwise
# Terraform and Argo CD would fight over the same objects.
#
# Every in-cluster object goes through the helm provider (no kubectl provider).
# The helm provider only connects to the cluster when it actually installs or
# removes something, so a single `terraform apply` can create the cluster and
# everything in it, and `terraform destroy` works after the cluster is gone.

# Authenticates with a short-lived token from `aws eks get-token`, as the same
# IAM identity that runs Terraform (the cluster creator, which EKS grants
# cluster-admin by default). Requires the AWS CLI on the machine running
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

locals {
  # Local chart that applies plain manifests unchanged (terraform/charts/raw).
  raw_chart = "${path.module}/../../charts/raw"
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

  lifecycle {
    # Install once; from then on Argo CD manages its own release.
    ignore_changes = all
  }

  # Nodes (and their IAM/CNI policies) must exist before any pod can start.
  depends_on = [module.eks]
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

# Destroy-time cleanup. Argo CD's apps create AWS resources Terraform doesn't
# track -- above all ALBs, from Ingresses -- and those block deleting the VPC.
# This runs first on `terraform destroy`, while the cluster and the AWS Load
# Balancer Controller are still up:
#   1. delete the root Application, so Argo CD stops re-creating things
#      (child Applications have no finalizer, so their workloads keep running)
#   2. delete every Ingress and LoadBalancer Service; the controller's
#      finalizer makes each delete wait until its ALB/NLB is gone
# Karpenter's nodes are handled separately: helm_release.karpenter_nodes
# waits for them to terminate before the controller is removed.
#
# Needs bash, kubectl and the AWS CLI on the machine running `terraform destroy`.
# Does nothing on apply.
resource "terraform_data" "pre_destroy_cleanup" {
  # A destroy-time provisioner can only read `self`, so keep what it needs here.
  input = {
    cluster_name = module.eks.cluster_name
    region       = var.aws_region
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -uo pipefail
      CLUSTER='${self.input.cluster_name}'
      REGION='${self.input.region}'

      if ! aws eks describe-cluster --name "$CLUSTER" --region "$REGION" >/dev/null 2>&1; then
        echo "pre-destroy: cluster $CLUSTER not found, nothing to clean up in-cluster"
        exit 0
      fi

      export KUBECONFIG="$(mktemp)"
      trap 'rm -f "$KUBECONFIG"' EXIT
      aws eks update-kubeconfig --name "$CLUSTER" --region "$REGION" --kubeconfig "$KUBECONFIG" >/dev/null

      echo "pre-destroy: deleting the root Application (stops GitOps)"
      kubectl -n argocd delete application root --ignore-not-found --timeout=5m || true

      echo "pre-destroy: deleting Ingresses (the AWS Load Balancer Controller removes their ALBs)"
      kubectl delete ingress --all --all-namespaces --timeout=10m || true

      echo "pre-destroy: deleting LoadBalancer Services"
      kubectl get svc --all-namespaces \
        -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' |
      while read -r ns name; do
        [ -n "$ns" ] && kubectl delete svc -n "$ns" "$name" --timeout=10m || true
      done

      echo "pre-destroy: done"
    EOT
  }

  # Destroyed before the root app and Argo CD (and so before the cluster).
  depends_on = [helm_release.argocd_root_app]
}
