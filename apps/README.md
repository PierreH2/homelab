# Deploy applications

Run commands from the repository root after [bootstrapping Argo CD](../central-argocd/BOOTSTRAP.md).
Publish changes to `main` before syncing: the parent application and its children track that branch.

## 1. Prepare storage

On each Longhorn node, install the [prerequisites](https://longhorn.io/docs/archives/1.10.1/deploy/install/):

```bash
sudo apt-get update
sudo apt-get install -y open-iscsi nfs-common
sudo modprobe iscsi_tcp
sudo systemctl enable --now iscsid
sudo mkdir -p /var/lib/longhorn
sudo chmod 700 /var/lib/longhorn
findmnt -T /var/lib/longhorn -o TARGET,SOURCE,FSTYPE,AVAIL
df -h /var/lib/longhorn
```

`nfs-common` is required for RWX volumes. Deploy Longhorn and wait for it to be `Synced` and `Healthy`:

```bash
kubectl apply -f apps/longhorn/application.yaml
kubectl -n argocd get application longhorn -w
kubectl -n longhorn-system get pods,nodes.longhorn.io
kubectl get storageclass longhorn
```

Wait for CSI components and a `Ready`, `Schedulable` Longhorn node. Make `longhorn` the only default
StorageClass if charts without an explicit class should use it. Its `Retain` policy leaves PVs and
data behind when PVCs are deleted; cleanup and recovery are manual.

For local access to the unauthenticated Longhorn UI:

```bash
kubectl -n longhorn-system port-forward svc/longhorn-frontend 8081:80
```

Open <http://localhost:8081>; do not expose the UI publicly without authentication.

## 2. Configure DNS and secrets

Delegate `piron.dev` to Cloudflare. Create a zone-scoped API token with **Zone / DNS / Edit** and
**Zone / Zone / Read** permissions. cert-manager uses Cloudflare DNS-01.
Create the required namespaces and provision the secrets before deploying applications:

The Cloudflare secret must be named `cloudflare-api-token` with key `api-token`. 

```bash
for ns in cert-manager envoy-gateway-system authentik github-runners grafana oauth2-proxy; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
done
kubectl -n cert-manager get secret cloudflare-api-token \
  -o go-template='{{if index .data "api-token"}}api-token present{{else}}api-token missing{{end}}{{"\n"}}'
```

### Cloudflare DDNS

The [DDNS CronJob](cloudflare-ddns/deploy/cronjob.yaml) runs every three minutes using the same token.
It manages A records for `piron.dev`, `*.piron.dev`, `argocd`, `authentik`, `dashboard`, `grafana`,
`plex`, `prometheus` and `registry` under `piron.dev`. It may create or delete A records for those
names; new records default to DNS only. AAAA records and `nas.lab.local` are not managed.

Before enabling it, check for conflicting CNAMEs, avoid other updaters for these names, and confirm
that the pods' outbound IPv4 is the public address to publish. Allow outbound HTTPS to
`api.cloudflare.com`, `www.cloudflare.com` and `connectivity.cloudflareclient.com`.
Add future public names to `IP4_DOMAINS`.

```bash
kubectl apply -f apps/cloudflare-ddns/application.yaml
kubectl -n argocd get application cloudflare-ddns
kubectl -n cert-manager get cronjob cloudflare-ddns
kubectl -n cert-manager create job --from=cronjob/cloudflare-ddns cloudflare-ddns-manual
kubectl -n cert-manager wait --for=condition=complete job/cloudflare-ddns-manual --timeout=180s
kubectl -n cert-manager logs job/cloudflare-ddns-manual
```

Use a unique manual job name, or delete the diagnostic job before reusing it.

## 3. Deploy networking and applications

Configure the router to forward TCP ports 80 and 443 to Envoy's MetalLB IP. The configured pool is
`192.168.1.240-192.168.1.245`, with `192.168.1.241` assigned to Envoy; adjust it for your LAN and
exclude the pool from DHCP. Use Cloudflare DNS-only mode for initial troubleshooting.

Deploy cert-manager and MetalLB, then check certificate issuance:

```bash
kubectl apply -f apps/cert-manager/application.yaml
kubectl apply -f apps/metallb/application.yaml
kubectl -n argocd get applications
kubectl get clusterissuer letsencrypt-cloudflare-prod
kubectl -n envoy-gateway-system describe certificate wildcard-piron-tech
kubectl -n envoy-gateway-system get orders,challenges
```

**cert-manager upgrade:** The configured 1.15.5 is an unsupported intermediate release and does
not fix Cloudflare DNS cleanup. The fix is available from 1.16.4; intermediate releases may not
support Kubernetes 1.37. [Back up resources](https://cert-manager.io/docs/devops-tips/backup/) and
follow the [upgrade guide](https://cert-manager.io/docs/installation/upgrade/) one minor version at
a time, checking all three cert-manager deployments after each sync. Do not delete the CRDs.

Wait for `Ready=True` on the ClusterIssuer and certificate, then deploy Envoy and the remaining apps:

```bash
kubectl apply -f apps/envoy-gateway-system/application.yaml
kubectl -n argocd get application envoy-gateway -w
kubectl apply -f central-argocd/central-application.yaml
kubectl -n argocd get applications
kubectl get pods,pvc -A
```

RKE2 1.37 manages the Gateway API CRDs; Envoy manages only its own CRDs. Automatic pruning for Envoy
is disabled during the transition: inspect orphaned resources before re-enabling it. Envoy 1.10
compatibility with Gateway API 1.7 is not explicitly stated in the official matrix.

For failures, inspect the affected pod or PVC with `kubectl describe`. The Kyverno image rewrite policy
is excluded by `.argoignore`; do not assume it is active. The GitHub runner secret and
RunnerDeployment use namespace `actions`, while the controller uses `github-runners`: reconcile
their configuration before enabling runners. Their existing RBAC grants `cluster-admin`.

## 4. Populate volumes

Adjust PVC sizes before deployment. Longhorn PVCs can be expanded, not reduced. Plex uses separate
`plex-config` (20 GiB) and `plex-media` (100 GiB) volumes; Apache uses `apache-content` (10 GiB).
New media and content volumes are empty.

Copy Plex media and connect the server to your account:

```bash
kubectl -n plex get pods
kubectl -n plex cp ./media/. <plex-pod>:/media
kubectl -n plex port-forward svc/plex-plex-media-server 32400:32400
```

Open <http://127.0.0.1:32400/web>, complete setup and add `/media` as a library. `PLEX_CLAIM` is
short-lived and is not stored in this repository.

Apache mounts its content read-only. To populate it, mount the PVC temporarily:

```bash
kubectl -n http-server run content-writer --image=busybox:1.36 --restart=Never \
  --overrides='{"spec":{"containers":[{"name":"content-writer","image":"busybox:1.36","command":["sleep","3600"],"volumeMounts":[{"name":"content","mountPath":"/content"}]}],"volumes":[{"name":"content","persistentVolumeClaim":{"claimName":"apache-content"}}]}}'
kubectl -n http-server wait --for=condition=Ready pod/content-writer --timeout=120s
kubectl -n http-server cp ./site/. content-writer:/content
kubectl -n http-server delete pod content-writer
```

Check file permissions. On a multi-node cluster, schedule the writer on the consumer's node or stop
the consumer: `ReadWriteOnce` volumes are not multi-node writable.
