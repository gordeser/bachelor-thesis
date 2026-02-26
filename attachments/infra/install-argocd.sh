#!/usr/bin/env bash
set -euo pipefail

# k8s namespace for argo cd
ARGOCD_NAMESPACE="argocd"

# k3s manifest for argo cd (by default v3.2.3 is used)
ARGOCD_MANIFEST_URL="${ARGOCD_MANIFEST_URL:-https://raw.githubusercontent.com/argoproj/argo-cd/v3.2.3/manifests/install.yaml}"

echo "[INFO] Checking kubectl util..."
if ! command -v kubectl >/dev/null 2>&1; then
  echo "[ERROR] kubectl command not found."
  exit 1
fi

echo "[INFO] Checking access to the Kubernetes cluster..."
if ! kubectl version >/dev/null 2>&1; then
  echo "[ERROR] Cannot connect to the Kubernetes cluster"
  exit 1
fi

# get control-plane node IP for hostname
CONTROL_PLANE_IP=$(kubectl get nodes -l node-role.kubernetes.io/control-plane -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')

if [[ -z "${CONTROL_PLANE_IP}" ]]; then
  echo "[ERROR] Could not detect control-plane InternalIP"
  exit 1
fi

ARGOCD_HOST="argocd.${CONTROL_PLANE_IP}.sslip.io"

echo "[INFO] Creating namespace '${ARGOCD_NAMESPACE}' (if not exists)..."
# firstly, send yaml namespace resource to stdout, then apply it
# will ignore it if already exists
kubectl create namespace "${ARGOCD_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

echo "[INFO] Applying Argo CD manifests from:"
echo "       ${ARGOCD_MANIFEST_URL}"
kubectl apply -n "${ARGOCD_NAMESPACE}" -f "${ARGOCD_MANIFEST_URL}"

echo "[INFO] Waiting for Argo CD components to become Ready..."
# wait deployments
for deploy in argocd-applicationset-controller argocd-dex-server argocd-notifications-controller argocd-redis argocd-repo-server argocd-server; do
  echo "[INFO] Waiting for deployment/${deploy}..."
  if ! kubectl -n "${ARGOCD_NAMESPACE}" rollout status deployment/"${deploy}" --timeout=5m; then
    echo "[WARN] deployment/${deploy} not Ready yet"
  fi
done

# wait application controller
echo "[INFO] Waiting for statefulset/argocd-application-controller..."
if ! kubectl -n "${ARGOCD_NAMESPACE}" rollout status statefulset/argocd-application-controller --timeout=5m; then
echo "[WARN] statefulset/argocd-application-controller not Ready yet"
fi

# serve Argo CD UI over HTTP (no TLS), for test environment
echo
echo "[INFO] Make argcd-server run with --insecure flag..."
if kubectl -n "${ARGOCD_NAMESPACE}" get deployment argocd-server >/dev/null 2>&1; then
  echo "[INFO] Patching argocd-server deployment to add '--insecure' flag..."
  kubectl -n "${ARGOCD_NAMESPACE}" patch deployment argocd-server \
    --type json \
    -p='[
      {
        "op": "add",
        "path": "/spec/template/spec/containers/0/args/-",
        "value": "--insecure"
      }
    ]'
  echo "[INFO] Waiting for argocd-server rollout after patch..."
  kubectl -n "${ARGOCD_NAMESPACE}" rollout status deployment/argocd-server --timeout=5m || echo "[WARN] argocd-server rollout not Ready yet"
else
  echo "[WARN] deployment/argocd-server not found in namespace ${ARGOCD_NAMESPACE}"
fi

echo "[INFO] Checking that argocd-server Service exists..."
if ! kubectl -n "${ARGOCD_NAMESPACE}" get svc argocd-server >/dev/null 2>&1; then
  echo "[ERROR] Service 'argocd-server' not found."
  exit 1
fi

# Create ingress for argo cd ui
echo
echo "[INFO] Creating Ingress for Argo CD at ${ARGOCD_HOST}"
cat <<EOF | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: argocd-server-ingress
  namespace: ${ARGOCD_NAMESPACE}
  annotations:
    kubernetes.io/ingress.class: "traefik"
    traefik.ingress.kubernetes.io/router.entrypoints: web
spec:
  rules:
    - host: ${ARGOCD_HOST}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: argocd-server
                port:
                  number: 80
EOF

echo "[INFO] Ingress for argocd-server created/updated:"
kubectl -n "${ARGOCD_NAMESPACE}" get ingress argocd-server-ingress

# https://argo-cd.readthedocs.io/en/stable/operator-manual/declarative-setup/#repositories
echo
echo "==================== REPOSITORY BOOTSTRAP ===================="

# Optional repository bootstrap
# If any of variables are missing -> skip
REPO_URL="${REPO_URL:-}"
REPO_USERNAME="${REPO_USERNAME:-}"
REPO_PASSWORD="${REPO_PASSWORD:-}"

if [[ -z "${REPO_URL}" || -z "${REPO_USERNAME}" || -z "${REPO_PASSWORD}" ]]; then
  echo "[WARN] Repository bootstrap is not configured."
  echo "[WARN] Missing one of: REPO_URL, REPO_USERNAME, REPO_PASSWORD"
  echo "[WARN] Skipping repository registration in Argo CD."
else
  echo "[INFO] Registering Git repository in Argo CD..."

  kubectl -n "${ARGOCD_NAMESPACE}" apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: private-repo
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: repository
type: Opaque
stringData:
  type: git
  name: private-repo
  project: default
  url: ${REPO_URL}
  username: ${REPO_USERNAME}
  password: ${REPO_PASSWORD}
EOF

  echo "[INFO] Repository is registered."
fi

echo "=============================================================="


echo
echo "[INFO] Fetching initial admin password..."
if kubectl -n "${ARGOCD_NAMESPACE}" get secret argocd-initial-admin-secret >/dev/null 2>&1; then
  ADMIN_PASSWORD=$(kubectl -n "${ARGOCD_NAMESPACE}" get secret argocd-initial-admin-secret \
    -o jsonpath="{.data.password}" | base64 -d || true)

  echo "==================== Argo CD ACCESS ===================="
  echo "Username: admin"
  echo "Password: ${ADMIN_PASSWORD}"
  echo
  echo "Open in browser (HTTP):"
  echo "  http://${ARGOCD_HOST}/"
  echo "========================================================"
else
  echo "[WARN] Secret 'argocd-initial-admin-secret' not found in namespace ${ARGOCD_NAMESPACE}."
fi
