# terraform/global/dns

The public Route 53 hosted zone for **`demo.luccao.online`**, the subdomain
the cluster's services live under:

- `https://demo-app.demo.luccao.online`
- `https://demo-app-02.demo.luccao.online`
- `https://argocd.demo.luccao.online`
- `https://grafana.demo.luccao.online`

Only the `demo.` subdomain is handed to Route 53. `luccao.online` itself keeps
its current DNS at GoDaddy, so its website or email aren't affected. This is a
separate Terraform folder with its own state, so the zone, and the NS records
pointing at it, survive every `terraform destroy` of the cluster.

## One-time setup

**1. Check whether the zone already exists.** A second zone for the same name
would get different nameservers, and `terraform/envs/dev` fails with
"multiple Route 53 Hosted Zones matched".

```bash
aws route53 list-hosted-zones-by-name --dns-name demo.luccao.online \
  --query 'HostedZones[?Name==`demo.luccao.online.`].[Id,Config.PrivateZone]' --output text
```

- **Nothing printed:** go on with step 2.
- **A zone is printed:** adopt it instead of creating a new one, then go on
  with step 2:
  ```bash
  cd terraform/global/dns
  terraform init
  terraform import aws_route53_zone.this <zone id, the part after /hostedzone/>
  ```

**2. Create (or adopt) the zone and get its nameservers.**

```bash
cd terraform/global/dns
terraform init
terraform apply
terraform output name_servers
```

**3. Delegate `demo.` to it at GoDaddy.** In GoDaddy: My Products ->
`luccao.online` -> DNS -> **DNS Records** -> Add New Record, four times:

| Type | Name | Value | TTL |
|---|---|---|---|
| NS | `demo` | first server from `name_servers` | 1 hour |
| NS | `demo` | second server | 1 hour |
| NS | `demo` | third server | 1 hour |
| NS | `demo` | fourth server | 1 hour |

Enter each server exactly as printed (`ns-123.awsdns-45.com` etc.), without a
trailing dot. Don't change the domain's **Nameservers** setting: that would
move all of `luccao.online` away from GoDaddy's DNS.

If `luccao.online`'s nameservers already point at a Route 53 zone (rather than
GoDaddy), add the same four NS records named `demo` in **that** zone instead.

**4. Wait until the delegation is live** (usually minutes, up to the TTL):

```bash
dig +short NS demo.luccao.online @8.8.8.8 | sort
```

It must print the **same 4 servers** as `terraform output name_servers`.

**5. Then build the cluster** with `terraform/envs/dev` (`terraform apply`).
Its certificate (`*.demo.luccao.online`) is validated through this zone, so
it only succeeds once step 4 shows the right servers.

## Later

Nothing to do on cluster rebuilds: the zone stays, and so do the NS records
at GoDaddy. Records inside it (certificate validation, one per service from
external-dns) come and go with the cluster.
