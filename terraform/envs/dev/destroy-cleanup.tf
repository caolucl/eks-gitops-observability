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
