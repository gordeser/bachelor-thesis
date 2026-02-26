#!/usr/bin/env bash
set -euo pipefail

# export variables for k3s version and channel, used by k3s installer
export INSTALL_K3S_VERSION="${INSTALL_K3S_VERSION:-v1.33.6+k3s1}" # v1.33.6+k3s1 is default

# Usage info
if [[ $# -ne 2 ]]; then
  echo "Usage: sudo $0 <SERVER_IP> <K3S_TOKEN>"
  exit 1
fi

# environment variables to connect to control-plane, used by k3s installer
export K3S_URL="https://$1:6443"
export K3S_TOKEN="$2"

# Check if run as sudo
if [[ "$EUID" -ne 0 ]]; then
  echo "Please run as root (sudo ./install-k3s-worker.sh <SERVER_IP> <K3S_TOKEN>)"
  exit 1
fi

echo "[INFO] Updating system packages..."
apt-get update -y
apt-get install -y curl

echo "[INFO] Installing k3s agent (worker node)..."

# "agent": install as worker node
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="
  agent
" sh -s -

echo "[INFO] k3s agent installed."
echo "[INFO] Worker node installation finished."

echo
echo "[INFO] To verify that this node joined the cluster, run on the server node:"
echo "  sudo kubectl get nodes -o wide"
