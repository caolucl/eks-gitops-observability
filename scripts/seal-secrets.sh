#!/usr/bin/env bash
# Generates the cluster's secrets and writes them to secrets/ as SealedSecrets,
# which are safe to commit. Plain values never touch the disk.
#
# Usage (from the repo root, with kubectl pointed at the cluster):
#   scripts/seal-secrets.sh                      # every group, new random passwords
#   scripts/seal-secrets.sh demo-app-02          # only the groups you name
#   scripts/seal-secrets.sh --refresh-cert ...   # re-fetch the public certificate first
#   PG_PASSWORD=... scripts/seal-secrets.sh default   # or supply any value yourself
#
# Groups (one folder each under secrets/):
#   default      postgres-auth + demo-app-db      (postgres, demo-app)
#   monitoring   grafana-admin                    (Grafana)
#   demo-app-02  postgres-auth + demo-app-db      (postgres-02, demo-app-02)
#
# Sealing a group gives it NEW passwords. If that group's Postgres already has
# data, set the new passwords inside it before pushing (secrets/README.md,
# "Rotating passwords") -- so name only the groups you mean to change.
#
# Needs: kubectl, kubeseal, openssl. The Sealed Secrets controller must be
# running (argocd/apps/sealed-secrets.yaml) to fetch its certificate the first
# time; after that, sealing works offline from secrets/pub-cert.pem.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
CERT=secrets/pub-cert.pem
ALL_GROUPS=(default monitoring demo-app-02)

refresh=false
groups=()
for arg in "$@"; do
  case "$arg" in
    --refresh-cert) refresh=true ;;
    default|monitoring|demo-app-02) groups+=("$arg") ;;
    *) echo "Unknown argument: $arg (groups: ${ALL_GROUPS[*]})" >&2; exit 2 ;;
  esac
done
[[ ${#groups[@]} -eq 0 ]] && groups=("${ALL_GROUPS[@]}")

if $refresh || [[ ! -s "$CERT" ]]; then
  echo "Fetching the controller's public certificate -> $CERT"
  kubeseal --fetch-cert \
    --controller-name sealed-secrets-controller \
    --controller-namespace kube-system > "$CERT"
fi

# 24 URL-safe characters (no / + =), so they can go straight into DATABASE_URL.
gen() { openssl rand -base64 48 | tr -d '/+=\n' | cut -c1-24; }

# Reads a Secret manifest on stdin, writes the sealed version to $1.
seal() {
  mkdir -p "$(dirname "$1")"
  kubeseal --cert "$CERT" --format yaml > "$1"
  echo "  wrote $1"
}

# A Postgres + demo app pair in one namespace: the database's passwords, and
# the app's DATABASE_URL pointing at that database with the same password.
#   $1 namespace   $2 Postgres service host   $3 demo password   $4 admin password
seal_pair() {
  kubectl create secret generic postgres-auth -n "$1" \
    --from-literal=password="$3" \
    --from-literal=postgres-password="$4" \
    --dry-run=client -o yaml | seal "secrets/$1/postgres-auth.yaml"
  kubectl create secret generic demo-app-db -n "$1" \
    --from-literal=DATABASE_URL="postgresql://demo:$3@$2:5432/demo" \
    --dry-run=client -o yaml | seal "secrets/$1/demo-app-db.yaml"
}

summary=""
echo "Sealing secrets:"
for g in "${groups[@]}"; do
  case "$g" in
    default)
      PG_PASSWORD="${PG_PASSWORD:-$(gen)}"
      PG_ADMIN_PASSWORD="${PG_ADMIN_PASSWORD:-$(gen)}"
      seal_pair default postgres-postgresql "$PG_PASSWORD" "$PG_ADMIN_PASSWORD"
      summary+="  default      Postgres \"demo\":     $PG_PASSWORD"$'\n'
      summary+="  default      Postgres \"postgres\": $PG_ADMIN_PASSWORD"$'\n'
      ;;
    monitoring)
      GRAFANA_PASSWORD="${GRAFANA_PASSWORD:-$(gen)}"
      kubectl create secret generic grafana-admin -n monitoring \
        --from-literal=admin-user=admin \
        --from-literal=admin-password="$GRAFANA_PASSWORD" \
        --dry-run=client -o yaml | seal secrets/monitoring/grafana-admin.yaml
      summary+="  monitoring   Grafana \"admin\":     $GRAFANA_PASSWORD"$'\n'
      ;;
    demo-app-02)
      PG02_PASSWORD="${PG02_PASSWORD:-$(gen)}"
      PG02_ADMIN_PASSWORD="${PG02_ADMIN_PASSWORD:-$(gen)}"
      seal_pair demo-app-02 postgres-02-postgresql "$PG02_PASSWORD" "$PG02_ADMIN_PASSWORD"
      summary+="  demo-app-02  Postgres \"demo\":     $PG02_PASSWORD"$'\n'
      summary+="  demo-app-02  Postgres \"postgres\": $PG02_ADMIN_PASSWORD"$'\n'
      ;;
  esac
done

cat <<MSG

Done. Values used (shown once -- store them in your password manager):
$summary
If a Postgres already has data, its stored passwords don't change on their own.
Set them before you push (see secrets/README.md, "Rotating passwords").
MSG
