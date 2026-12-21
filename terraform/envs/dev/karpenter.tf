# Stage 7 (moved to Terraform): Karpenter controller + NodePool/EC2NodeClass.
#
# The AWS side (IRSA role, interruption queue, discovery tags) still comes from
# module.karpenter in main.tf. Installing the chart here, instead of from an
# Argo CD Application, means its Helm values are wired straight from those
# module outputs -- no <account-id> placeholders, no copying role ARNs into
# YAML -- and `terraform destroy` can drain Karpenter's nodes before it removes
# the controller (see the wait/depends_on chain below).
#
# Providers (helm, kubectl) are configured in argocd.tf.

# CRDs as their own release: the main chart only installs CRDs on first
# install and never upgrades them. The separate karpenter-crd chart does, so
# a version bump updates the NodePool/EC2NodeClass schemas too.
resource "helm_release" "karpenter_crd" {
  name       = "karpenter-crd"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter-crd"
  version    = var.karpenter_version
  namespace  = "kube-system"

  depends_on = [module.eks]
}

resource "helm_release" "karpenter" {
  name       = "karpenter"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter"
  version    = var.karpenter_version
  namespace  = "kube-system"
  skip_crds  = true # owned by helm_release.karpenter_crd

  wait    = true
  timeout = 600

  values = [yamlencode({
    replicas = 1

    # Keep the controller on the managed node group, never on a node it
    # provisioned itself (it would be deleting the ground it stands on).
    affinity = {
      nodeAffinity = {
        requiredDuringSchedulingIgnoredDuringExecution = {
          nodeSelectorTerms = [{
            matchExpressions = [{
              key      = "karpenter.sh/nodepool"
              operator = "DoesNotExist"
            }]
          }]
        }
      }
    }

    controller = {
      resources = {
        requests = { cpu = "200m", memory = "256Mi" }
        limits   = { cpu = "500m", memory = "512Mi" }
      }
    }

    serviceAccount = {
      annotations = {
        "eks.amazonaws.com/role-arn" = module.karpenter.controller_role_arn
      }
    }

    settings = {
      clusterName       = module.eks.cluster_name
      interruptionQueue = module.karpenter.interruption_queue_name
      # clusterEndpoint left unset -- Karpenter discovers it via eks:DescribeCluster.
    }
  })]

  depends_on = [helm_release.karpenter_crd]
}

# EC2NodeClass: *how* to launch nodes in AWS (AMI, subnets, security groups,
# IAM role). Rendered from a template so cluster name and role come from Terraform.
resource "kubectl_manifest" "karpenter_ec2nodeclass" {
  yaml_body = templatefile("${path.module}/../../../karpenter/ec2nodeclass.yaml.tftpl", {
    cluster_name   = module.eks.cluster_name
    node_role_name = module.karpenter.node_iam_role_name
  })

  # On destroy, wait until Karpenter's finalizer releases it (i.e. every node
  # it launched is gone) before Terraform moves on to the controller.
  wait = true

  depends_on = [helm_release.karpenter]
}

# NodePool: *which* nodes Karpenter may create, and the CPU ceiling.
resource "kubectl_manifest" "karpenter_nodepool" {
  yaml_body = file("${path.module}/../../../karpenter/nodepool.yaml")

  # Destroy order (reverse of create): NodePool -> EC2NodeClass -> controller
  # -> CRDs. Deleting the NodePool first makes the still-running controller
  # drain and terminate its EC2 instances, so none are left blocking the VPC.
  wait = true

  depends_on = [kubectl_manifest.karpenter_ec2nodeclass]
}

resource "kubectl_manifest" "karpenter_ec2nodeclass_spot" {
  yaml_body = <<-YAML
    apiVersion: karpenter.k8s.aws/v1
    kind: EC2NodeClass
    metadata:
      name: default
    spec:
      role: ${module.karpenter.node_iam_role_name}
      amiSelectorTerms:
        - alias: al2023@latest
      subnetSelectorTerms:
        - tags:
            karpenter.sh/discovery: ${module.eks.cluster_name}
      securityGroupSelectorTerms:
        - tags:
            karpenter.sh/discovery: ${module.eks.cluster_name}
      tags:
        project: eks-gitops-observability
        stage: "7-autoscaling"
  YAML

  wait       = true
  depends_on = [helm_release.karpenter]
}

resource "kubectl_manifest" "karpenter_nodepool_spot" {
  yaml_body = <<-YAML
    apiVersion: karpenter.sh/v1
    kind: NodePool
    metadata:
      name: default
    spec:
      template:
        spec:
          nodeClassRef:
            group: karpenter.k8s.aws
            kind: EC2NodeClass
            name: default
          requirements:
            - key: kubernetes.io/arch
              operator: In
              values: ["amd64"]
            - key: karpenter.sh/capacity-type
              operator: In
              values: ["spot"]
            - key: karpenter.k8s.aws/instance-category
              operator: In
              values: ["t", "c", "m"]
            - key: karpenter.k8s.aws/instance-size
              operator: In
              values: ["small", "medium", "large"]
          expireAfter: 168h
      limits:
        cpu: "16"
      disruption:
        consolidationPolicy: WhenEmptyOrUnderutilized
        consolidateAfter: 30s
  YAML

  wait       = true
  depends_on = [kubectl_manifest.karpenter_ec2nodeclass_spot]
}
