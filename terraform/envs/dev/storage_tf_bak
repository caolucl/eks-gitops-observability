# Second gp3 class for data you don't want to lose: volumes survive PVC
# deletion (Retain), are encrypted, can be resized, and get more IOPS and
# throughput than the gp3 baseline. Not the default -- a PVC opts in with
# storageClassName: gp3-retain.
resource "kubectl_manifest" "gp3_retain_storageclass" {
  yaml_body = <<-YAML
    apiVersion: storage.k8s.io/v1
    kind: StorageClass
    metadata:
      name: gp3-retain
    provisioner: ebs.csi.aws.com
    volumeBindingMode: WaitForFirstConsumer
    reclaimPolicy: Retain
    allowVolumeExpansion: true
    parameters:
      type: gp3
      encrypted: "true"
      iops: "4000"        # gp3 baseline is 3000 (max 16000)
      throughput: "250"   # MiB/s, baseline is 125 (max 1000)
  YAML

  depends_on = [module.eks]
}
