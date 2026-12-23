# secrets/

SealedSecrets, one folder per namespace. They're encrypted with the Sealed
Secrets controller's public key (`pub-cert.pem`), so they're safe to commit:
only the controller in the cluster can decrypt them. The `secrets` Argo CD
app (`argocd/apps/secrets.yaml`) syncs this folder, and the controller turns
each one into an ordinary Secret with the same name and namespace.

| File | Secret | Used by |
|---|---|---|
| `default/postgres-auth.yaml` | `postgres-auth` (`password`, `postgres-password`) | Postgres chart, `auth.existingSecret` |
| `default/demo-app-db.yaml` | `demo-app-db` (`DATABASE_URL`) | demo-app chart, `database.existingSecret` |
| `monitoring/grafana-admin.yaml` | `grafana-admin` (`admin-user`, `admin-password`) | Grafana, `admin.existingSecret` |
| `demo-app-02/postgres-auth.yaml` | `postgres-auth` (`password`, `postgres-password`) | postgres-02 chart, `auth.existingSecret` |
| `demo-app-02/demo-app-db.yaml` | `demo-app-db` (`DATABASE_URL`, pointing at `postgres-02-postgresql`) | demo-app-02, `database.existingSecret` |

## Creating or changing them

```bash
scripts/seal-secrets.sh demo-app-02   # only that group: default, monitoring or demo-app-02
scripts/seal-secrets.sh               # every group (new passwords for all of them)
git add secrets && git commit -m "Rotate secrets" && git push
```

A sealed value is bound to its name and namespace. Renaming a Secret or moving
it to another namespace means sealing it again.

## Rotating passwords

Postgres sets its passwords only when it first initialises an empty volume.
On an existing database, change them inside Postgres to the new values
*before* pushing the new SealedSecrets:

```bash
OLD_ADMIN=$(kubectl get secret postgres-auth -n default -o jsonpath='{.data.postgres-password}' | base64 -d)
kubectl exec -it postgres-postgresql-0 -n default -- env PGPASSWORD="$OLD_ADMIN" psql -U postgres \
  -c "ALTER USER demo WITH PASSWORD '<new demo password>';" \
  -c "ALTER USER postgres WITH PASSWORD '<new postgres password>';"
```

Then push, and restart the app so it reads the new `DATABASE_URL`:
`kubectl rollout restart deploy/demo-app-demo-app -n default`.

Grafana has no persistent storage here, so it picks up its new admin password
the next time its pod starts.

## Back up the controller's private key

The controller creates its key pair on first start. If the cluster is
destroyed and rebuilt, the new controller gets a **new** key and can't decrypt
anything in this folder. Either keep a backup of the key (never in Git):

```bash
kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > sealed-secrets-key.yaml
# store it in a password manager or AWS Secrets Manager
```

and restore it on a new cluster *before* the controller starts
(`kubectl apply -f sealed-secrets-key.yaml`, then restart the controller), or
re-run `scripts/seal-secrets.sh --refresh-cert` after every rebuild and push
the re-sealed files.

The controller also adds a new key every 30 days. Old keys are kept, so
existing SealedSecrets keep working, but take a fresh backup now and then.
