# gp3 as the cluster's default StorageClass, backed by the EBS CSI driver
# addon (module.eks). EKS creates no usable default class, so without this
# every PVC (Postgres, Prometheus) stays Pending.
resource "kubectl_manifest" "gp3_storageclass" {
  yaml_body = file("${path.module}/storageclass.yaml")

  # The provisioner (ebs.csi.aws.com) comes from the EBS CSI addon.
  depends_on = [module.eks]
}
