# terraform/envs/dev

Root Terraform config for the dev environment — wires up the `vpc`, `eks`,
and `ecr` modules. Local state (no remote backend configured yet).

```
cp terraform.tfvars.example terraform.tfvars   # restrict public_access_cidrs to your IP
terraform init
terraform plan
terraform apply
```

`terraform output configure_kubectl` prints the `aws eks update-kubeconfig`
command to point `kubectl` at the new cluster once it's up.

EKS doesn't create or default a StorageClass, so Terraform does:
`storage.tf` applies `gp3` (the default, from `storageclass.yaml`), so
PersistentVolumeClaims such as Postgres's can bind.

A single `terraform apply` builds everything, cluster included: every
in-cluster object (Argo CD, its root app, Karpenter and its NodePool, the
StorageClasses) goes through the helm provider, which doesn't need the
cluster to exist at plan time.

`terraform destroy` first deletes all Argo CD Applications and cleans up what
their apps created in AWS (ALBs from Ingresses, LoadBalancer Services, and the
controller's target groups and security groups), then waits for Karpenter's
nodes to terminate and removes anything Karpenter left behind (instances, its
instance profile), so nothing blocks the VPC or the node IAM role. See
destroy-cleanup.tf. It needs bash, kubectl and the AWS CLI on the machine that
runs it.

The in-cluster releases depend on `module.vpc` as well as `module.eks`, so the
NAT gateway and routes are removed only after everything in the cluster is
gone. Otherwise Karpenter and the AWS Load Balancer Controller lose access to
AWS mid-destroy, their finalizers never finish, and the Helm uninstalls hang.
