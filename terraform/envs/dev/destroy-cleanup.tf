# Destroy-time cleanup. Argo CD's apps create AWS resources Terraform doesn't
# track -- above all ALBs, from Ingresses -- and those block detaching the
# internet gateway and deleting the VPC. This runs first on `terraform destroy`:
#
#   1. In the cluster (if it still exists): delete every Argo CD Application
#      (finalizers removed, workloads kept), so Argo CD stops re-creating
#      things, then every Ingress and LoadBalancer Service. The AWS Load
#      Balancer Controller deletes their load balancers.
#   2. In AWS (always): delete any load balancer, target group and security
#      group the controller tagged with this cluster's name, first removing
#      rules in other groups that point at those security groups. That covers
#      a controller that was already gone or stuck.
#   3. Fail the destroy if any of them still exist, rather than let Terraform
#      go on and hit "mapped public address(es)" on the internet gateway, or
#      wait half an hour on the VPC, after the cluster is gone.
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

        # Delete every Argo CD Application, without deleting what they
        # deployed. Finalizers are removed first, so this doesn't depend on
        # the Argo CD controller still running -- otherwise the root app can
        # hang, and children left behind keep re-creating Ingresses (selfHeal).
        echo "pre-destroy: deleting all Argo CD Applications (stops GitOps)"
        for app in $(kubectl get applications -n argocd -o name 2>/dev/null); do
          kubectl patch "$app" -n argocd --type merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1 || true
        done
        kubectl delete applications --all -n argocd --wait=false >/dev/null 2>&1 || true
        for _ in $(seq 12); do
          [ -z "$(kubectl get applications -n argocd -o name 2>/dev/null)" ] && break
          sleep 5
        done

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
      # Security groups. The controller's shared backend group (k8s-traffic-*)
      # is referenced by rules in the cluster/node security groups, and AWS
      # refuses to delete a group while another group's rule points at it.
      # Remove those rules first, then delete.
      for arn in $(tagged ec2:security-group); do
        sg="$${arn##*/}"
        aws ec2 describe-security-group-rules --region "$REGION" \
          --query "SecurityGroupRules[?ReferencedGroupInfo.GroupId=='$sg' && GroupId!='$sg'].[GroupId,SecurityGroupRuleId,IsEgress]" \
          --output text 2>/dev/null |
        while read -r gid rid egress; do
          [ -z "$rid" ] && continue
          if [ "$egress" = "True" ]; then
            aws ec2 revoke-security-group-egress --region "$REGION" --group-id "$gid" --security-group-rule-ids "$rid" >/dev/null 2>&1 || true
          else
            aws ec2 revoke-security-group-ingress --region "$REGION" --group-id "$gid" --security-group-rule-ids "$rid" >/dev/null 2>&1 || true
          fi
        done
      done
      for _ in 1 2; do   # groups can also reference each other: two passes
        for arn in $(tagged ec2:security-group); do
          aws ec2 delete-security-group --region "$REGION" --group-id "$${arn##*/}" >/dev/null 2>&1 &&
            echo "pre-destroy: deleted security group $${arn##*/}"
        done
      done

      # 3. Stop here, while it can still be fixed, if anything remains
      left="$(tagged elasticloadbalancing:loadbalancer; tagged ec2:security-group)"
      if [ -n "$left" ]; then
        echo "pre-destroy: these still exist and would block deleting the VPC;" >&2
        echo "delete them, then run terraform destroy again:" >&2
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

# Second destroy-time step, after Karpenter's NodePool and EC2NodeClass are
# gone and before the node IAM role and the cluster are deleted. Karpenter
# normally terminates its instances and deletes the instance profile it made
# for the node role; if the controller was interrupted, either can be left
# behind -- a running instance keeps the VPC busy, and the instance profile
# stops Terraform deleting the node role ("must remove roles from instance
# profile first").
#
# Ordering: helm_release.karpenter_nodes depends on this, so on destroy it runs
# after the nodes release is removed; it reads module.karpenter and module.eks,
# so it runs before those are destroyed.
resource "terraform_data" "karpenter_leftovers_cleanup" {
  input = {
    cluster_name = module.eks.cluster_name
    region       = var.aws_region
    node_role    = module.karpenter.node_iam_role_name
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -uo pipefail
      CLUSTER='${self.input.cluster_name}'
      REGION='${self.input.region}'
      ROLE='${self.input.node_role}'

      # Instances Karpenter launched for this cluster that are still around
      ids="$(aws ec2 describe-instances --region "$REGION" \
        --filters "Name=tag-key,Values=karpenter.sh/nodepool" \
                  "Name=tag:eks:eks-cluster-name,Values=$CLUSTER" \
                  "Name=instance-state-name,Values=pending,running,stopping,stopped" \
        --query 'Reservations[].Instances[].InstanceId' --output text 2>/dev/null)"
      if [ -n "$ids" ]; then
        echo "karpenter-cleanup: terminating leftover instances $ids"
        aws ec2 terminate-instances --region "$REGION" --instance-ids $ids >/dev/null
        aws ec2 wait instance-terminated --region "$REGION" --instance-ids $ids || true
      fi

      # Instance profiles Karpenter created for the node role (named
      # <cluster>_<hash>). The managed node group's own profile (eks-*) is
      # left alone; EKS removes it with the node group.
      for ip in $(aws iam list-instance-profiles-for-role --role-name "$ROLE" \
                    --query 'InstanceProfiles[].InstanceProfileName' --output text 2>/dev/null); do
        case "$ip" in
          "$${CLUSTER}"_*)
            echo "karpenter-cleanup: deleting instance profile $ip"
            aws iam remove-role-from-instance-profile --instance-profile-name "$ip" --role-name "$ROLE" || true
            aws iam delete-instance-profile --instance-profile-name "$ip" || true
            ;;
        esac
      done
      echo "karpenter-cleanup: done"
    EOT
  }
}
