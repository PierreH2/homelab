##  Manual Bootstrap with Helm

Run these commands from the `central-argocd` directory.

### Step 1: Create namespace
```bash
kubectl create namespace argocd
```

### Step 2: Deploy ArgoCD with Helm
```bash
helm repo add argo https://argoproj.github.io/argo-helm
helm repo update
helm install argo-cd argo/argo-cd \
  --namespace argocd \
  --version "10.20.14" \
  -f argocd/values/values.yaml
```

This deploys:
- **Helm Chart**: argo-cd 10.20.14, bundling Argo CD v3.6.7
- **Values**: Configured for insecure HTTP (port 80)

### Step 3: Access Argo CD over SSH

On the VM, keep this port-forward running in one terminal:

```bash
kubectl -n argocd port-forward service/argo-cd-argocd-server 8080:80
```

On your **local computer**, open another terminal and start an SSH tunnel to
the VM. Replace the hostname if necessary:

```bash
ssh -N -L 8080:127.0.0.1:8080 pierre@pierrequiroule
```

then open <http://127.0.0.1:8080>.

Retrieve the password for the `admin` account:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d
```

### DEBUG: Fix DNS resolution (if needed)
If applications fail with DNS errors (e.g., "server misbehaving" or "dial tcp: lookup github.com"), fix CoreDNS to use public DNS servers:

```bash
# Modify CoreDNS manifest
sudo sed -i 's|forward . /etc/resolv.conf|forward . 8.8.8.8 1.1.1.1|' /var/lib/rancher/k3s/server/manifests/coredns.yaml

# Restart CoreDNS pods to apply changes
kubectl -n kube-system rollout restart deployment coredns

# Verify DNS works
kubectl run -it --rm debug-dns --image=busybox --restart=Never -- nslookup github.com
```

This resolves issues when the host's DNS (systemd-resolved) uses unreachable IPv6 servers.
