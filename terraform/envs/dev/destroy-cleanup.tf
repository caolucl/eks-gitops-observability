# Destroy-time cleanup. Argo CD's apps create AWS resources Terraform doesn't
# track -- above all ALBs, from Ingresses -- and those block detaching the
# internet gateway and deleting the VPC. This runs first on `terraform destroy`:
#
#   1. In the cluster (if it still exists): delete the root Application, so
#      Argo CD stops re-creating things, then every Ingress and LoadBalancer
#      Service. The AWS Load Balancer Controller deletes their load balancers.
#   2. In AWS (always): delete any load balancer, target group and security
#      group the controller tagged with this cluster's name. That covers a
#      controller that was already gone or stuck.
#   3. Fail the destroy if any of those load balancers still exist, rather
#      than let Terraform go on and hit "mapped public address(es)" on the
#      internet gateway after the cluster is gone.
#
# depends_on matters for ordering: on destroy, this runs before everything it
# depends on is removed -- the root app, and Karpenter's nodes (where the
# Load Balancer Controller may be running).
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
      TAG="elbv2.k8s.aws/cluster"

      tagged() {  # ARNs of resources of type $1 that the controller tagged with this cluster
        aws resourcegroupstaggingapi get-resources --region "$REGION" \
          --resource-type-filters "$1" --tag-filters "Key=$TAG,Values=$CLUSTER" \
          --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null | tr '\t' '\n' | sed '/^$/d'
      }

      # 1. In the cluster
      if aws eks describe-cluster --name "$CLUSTER" --region "$REGION" >/dev/null 2>&1; then
        export KUBECONFIG="$(mktemp)"
        trap 'rm -f "$KUBECONFIG"' EXIT
        aws eks update-kubeconfig --name "$CLUSTER" --region "$REGION" --kubeconfig "$KUBECONFIG" >/dev/null

        echo "pre-destroy: deleting the root Application (stops GitOps)"
        kubectl -n argocd delete application root --ignore-not-found --timeout=5m || true

        echo "pre-destroy: deleting Ingresses and LoadBalancer Services"
        kubectl delete ingress --all --all-namespaces --wait=false || true
        kubectl get svc --all-namespaces \
          -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' |
        while read -r ns name; do
          [ -n "$ns" ] && kubectl delete svc -n "$ns" "$name" --wait=false || true
        done

        echo "pre-destroy: waiting up to 5 min for the controller to remove load balancers"
        for _ in $(seq 30); do
          [ -z "$(tagged elasticloadbalancing:loadbalancer)" ] && break
          sleep 10
        done
      else
        echo "pre-destroy: cluster $CLUSTER not found, skipping in-cluster cleanup"
      fi

      # 2. In AWS: whatever the controller didn't remove
      for arn in $(tagged elasticloadbalancing:loadbalancer); do
        echo "pre-destroy: deleting leftover load balancer $arn"
        aws elbv2 delete-load-balancer --region "$REGION" --load-balancer-arn "$arn" || true
      done
      for _ in $(seq 30); do   # their network interfaces take a while to go
        [ -z "$(tagged elasticloadbalancing:loadbalancer)" ] && break
        sleep 10
      done
      for arn in $(tagged elasticloadbalancing:targetgroup); do
        aws elbv2 delete-target-group --region "$REGION" --target-group-arn "$arn" >/dev/null 2>&1 || true
      done
      # Security groups can reference each other: two passes.
      for _ in 1 2; do
        for arn in $(tagged ec2:security-group); do
          aws ec2 delete-security-group --region "$REGION" --group-id "$${arn##*/}" >/dev/null 2>&1 || true
        done
      done

      # 3. Stop here, while it can still be fixed, if load balancers remain
      left="$(tagged elasticloadbalancing:loadbalancer)"
      if [ -n "$left" ]; then
        echo "pre-destroy: these load balancers still exist; delete them, then run terraform destroy again:" >&2
        echo "$left" >&2
        exit 1
      fi
      echo "pre-destroy: done"
    EOT
  }

  # Destroyed before the root app, Argo CD and Karpenter's nodes -- so the
  # Load Balancer Controller is still running while this cleans up.
  depends_on = [helm_release.argocd_root_app, helm_release.karpenter_nodes]
}
