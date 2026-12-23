# terraform/global/dns

The public Route 53 hosted zone for `luccao.online`. It's a separate Terraform
folder with its own state, so the zone, and with it GoDaddy's nameserver
setting, survives every `terraform destroy` of the cluster.

## One-time setup

**1. Check whether a zone already exists.** A second zone for the same
domain would get different nameservers, and `terraform/envs/dev` fails with
"multiple Route 53 Hosted Zones matched".

```bash
aws route53 list-hosted-zones-by-name --dns-name luccao.online \
  --query 'HostedZones[?Name==`luccao.online.`].[Id,Config.PrivateZone]' --output text
```

- **Nothing printed:** continue with step 2.
- **A zone is printed:** adopt it instead of creating a new one, then go on
  with step 2. `terraform apply` will show nothing to create.
  ```bash
  cd terraform/global/dns
  terraform init
  terraform import aws_route53_zone.this <zone id, the part after /hostedzone/>
  ```
- **More than one is printed:** keep the one GoDaddy already points to (or any
  one, if none) and delete the others in the Route 53 console.

**2. Create (or adopt) the zone and get its nameservers.**

```bash
cd terraform/global/dns
terraform init
terraform apply
terraform output name_servers
```

**3. Point GoDaddy at them.** My Products -> `luccao.online` -> DNS ->
Nameservers -> Change -> "I'll use my own nameservers". Enter the 4
`ns-....awsdns-....` names exactly as printed, without a trailing dot, and save.

**4. Wait until the delegation is live** (minutes, occasionally hours):

```bash
dig +short NS luccao.online @8.8.8.8 | sort
```

It must print the **same 4 servers** as `terraform output name_servers`.

**5. Then build the cluster** with `terraform/envs/dev` (`terraform apply`).
Its certificate validation only succeeds once step 4 shows the right servers.

## Later

Nothing to do on cluster rebuilds: the zone stays, and so does GoDaddy's
setting. Records created inside it (certificate validation, one per service
from external-dns) come and go with the cluster.
