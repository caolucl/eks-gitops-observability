#!/usr/bin/env bash
# Generates the cluster's secrets and writes them to secrets/ as SealedSecrets,
# which are safe to commit. Plain values never touch the disk.
#
# Usage (from the repo root, with kubectl pointed at the cluster):
#   scripts/seal-secrets.sh                 # new random passwords
#   PG_PASSWORD=... scripts/seal-secrets.sh # or supply any of them yourself
#   scripts/seal-secrets.sh --refresh-cert  # re-fetch the public certificate
#
# Needs: kubectl, kubeseal, openssl. The Sealed Secrets controller must be
# running (argocd/apps/sealed-secrets.yaml) to fetch its certificate the first
# time; after that, sealing works offline from secrets/pub-cert.pem.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
CERT=secrets/pub-cert.pem

if [[ "${1:-}" == "--refresh-cert" || ! -s "$CERT" ]]; then
  echo "Fetching the controller's public certificate -> $CERT"
  kubeseal --fetch-cert \
    --controller-name sealed-secrets-controller \
    --controller-namespace kube-system > "$CERT"
fi

# 24 URL-safe characters (no / + =), so they can go straight into DATABASE_URL.
gen() { openssl rand -base64 48 | tr -d '/+=\n' | cut -c1-24; }

PG_PASSWORD="${PG_PASSWORD:-$(gen)}"              # user "demo"
PG_ADMIN_PASSWORD="${PG_ADMIN_PASSWORD:-$(gen)}"  # user "postgres"
GRAFANA_PASSWORD="${GRAFANA_PASSWORD:-$(gen)}"    # Grafana "admin"

# Reads a Secret manifest on stdin, writes the sealed version to $1.
seal() {
  mkdir -p "$(dirname "$1")"
  kubeseal --cert "$CERT" --format yaml > "$1"
  echo "  wrote $1"
}

echo "Sealing secrets:"

kubectl create secret generic postgres-auth -n default \
  --from-literal=password="$PG_PASSWORD" \
  --from-literal=postgres-password="$PG_ADMIN_PASSWORD" \
  --dry-run=client -o yaml | seal secrets/default/postgres-auth.yaml

kubectl create secret generic demo-app-db -n default \
  --from-literal=DATABASE_URL="postgresql://demo:${PG_PASSWORD}@postgres-postgresql:5432/demo" \
  --dry-run=client -o yaml | seal secrets/default/demo-app-db.yaml

kubectl create secret generic grafana-admin -n monitoring \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$GRAFANA_PASSWORD" \
  --dry-run=client -o yaml | seal secrets/monitoring/grafana-admin.yaml

cat <<MSG

Done. Values used (shown once -- store them in your password manager):
  Postgres user "demo":      $PG_PASSWORD
  Postgres user "postgres":  $PG_ADMIN_PASSWORD
  Grafana user "admin":      $GRAFANA_PASSWORD

If Postgres already has data, its stored passwords don't change on their own.
Set them before you push (see secrets/README.md, "Rotating passwords").
MSG
