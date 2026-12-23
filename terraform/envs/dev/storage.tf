# gp3 as the cluster's default StorageClass (storageclass.yaml), backed by the
# EBS CSI driver addon (module.eks). EKS creates no usable default class, so
# without this every PVC (Postgres, Prometheus) stays Pending.
#
# An opt-in gp3-retain class (Retain, encrypted, extra IOPS) was switched
# off; to bring it back, add it to `manifests` below as a second
# StorageClass object.
resource "helm_release" "storage_classes" {
  name      = "storage-classes"
  chart     = local.raw_chart
  namespace = "kube-system"

  values = [yamlencode({
    manifests = [yamldecode(file("${path.module}/storageclass.yaml"))]
  })]

  # The provisioner comes from the EBS CSI addon.
  depends_on = [module.eks]
}
