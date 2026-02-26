#!/usr/bin/env bash
set -euo pipefail

# export variables for k3s version and channel, used by k3s installer
export INSTALL_K3S_VERSION="${INSTALL_K3S_VERSION:-v1.33.6+k3s1}" # v1.33.6+k3s1 is default

# Check if run as sudo
if [[ "$EUID" -ne 0 ]]; then
  echo "Please run as root (sudo ./install-k3s-server.sh)"
  exit 1
fi

echo "[INFO] Updating system packages..."
apt-get update -y
apt-get install -y curl

echo "[INFO] Detecting primary IP address..."
NODE_IP=$(hostname -I | awk '{print $1}')
if [[ -z "${NODE_IP}" ]]; then
  echo "[ERROR] Could not detect node IP (hostname -I returned empty)"
  exit 1
fi

echo "[INFO] Installing k3s server..."

# "server": install control-plane
# "--write-kubeconfig-mode=644": make kubeconfig readable for non-root users
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="
  server
  --write-kubeconfig-mode=644
" sh -s -

echo "[INFO] k3s server installed."

echo "[INFO] Waiting for k3s server to become Ready..."
sleep 10

KUBECONFIG_PATH=/etc/rancher/k3s/k3s.yaml
echo "[INFO] Node status:"
kubectl --kubeconfig ${KUBECONFIG_PATH} get nodes -o wide || true

echo
echo "==================== KUBECONFIG INFO ===================="
echo "[INFO] k3s kubeconfig is located at: ${KUBECONFIG_PATH}"
echo "[INFO] Example usage:"
echo "  sudo kubectl --kubeconfig ${KUBECONFIG_PATH} get nodes -o wide"
echo "========================================================="

echo
echo "==================== WORKER JOIN INFO ===================="
TOKEN_FILE="/var/lib/rancher/k3s/server/node-token"
if [[ -f "${TOKEN_FILE}" ]]; then
  TOKEN=$(cat "${TOKEN_FILE}")
  echo "[INFO] K3S_TOKEN: ${TOKEN}"
  echo
  echo "Use the following command on worker nodes (as root):"
  echo
  echo "./install-k3s-worker.sh ${NODE_IP} ${TOKEN}"
else
  echo "[ERROR] Token file not found at ${TOKEN_FILE}"
fi
echo "=========================================================="

echo "[INFO] Control-plane node installation finished."