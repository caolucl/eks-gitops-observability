# gp3 as the cluster's default StorageClass (storageclass.yaml), backed by the
# EBS CSI driver addon (module.eks). EKS creates no usable default class, so
# without this every PVC (Postgres, Prometheus) stays Pending.
#
# The opt-in gp3-retain class (storage_tf_bak) is switched off. To bring it
# back, add it to `manifests` below as a second StorageClass object.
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
