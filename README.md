# Homelab

> **Project status:** I’m keeping this repository public as a
> reference, but it is no longer actively maintained. I originally used it as
> the GitOps source of truth, with Argo CD continuously reconciling the
> homelab from its contents. As the setup grew to include personal experiments
> and projects I’m not ready to publish, I moved ongoing development to a
> private repository so that work can evolve privately.

This repository is a collection of manifests, charts, and scripts used to deploy
and manage my Kubernetes homelab (RKE2 running on Ubuntu Server).

## Architecture
The homelab currently runs on a Beelink SER9 MAX with Ubuntu Server and uses a
single-node RKE2 cluster. It was previously hosted on an Asus ROG laptop from 2022
and ran K3S; that laptop is no longer part of the homelab.

Applications are deployed using GitOps via ArgoCD and exposed to the Internet
through a Kubernetes API Gateway (Envoy), secured with TLS and OAuth2 authentication.

Persistent application data is provisioned by Longhorn on the Ubuntu host.
See `apps/README.md` for prerequisites, deployment, and storage configuration.

---

## TO DO

- [x] Install Ubuntu Server
- [x] Install RKE2
- [x] Deploy ArgoCD using Helm
- [x] Deploy applications using GitOps
- [x] Deploy longhorn for storage
- [x] Deploy a Kubernetes API Gateway (Traefik → Envoy)
- [x] Secure a DNS hostname (piron.dev)
- [x] Generate a Let's Encrypt certificate using cert-manager for the API Gateway
- [x] Secure application exposure to the Internet (rate limits & Google OAuth2)
- [x] Monitor the cluster using Prometheus & Grafana
- [x] Deploy GitHub Actions runners as pods on the Kubernetes cluster
- [x] Deploy a registry (Harbor) with kyverno to enforce Harbor project usage for images (registry.piron.dev/proxy/[IMAGE_NAME]:[TAG])
- [X] Deploy an IDP (Keycloak → Authentik)
- [ ] Deploy Tempo & Loki for distributed tracing and log aggregation
- [ ] Migrate to Istio to implement a service mesh
- [ ] Deploy a AI agent meta-harness (multica)

---

## Repository Structure

- `apps/` — Argo CD applications, Helm values, prerequisites, and Kubernetes manifests for each service
- `central-argocd/` — Argo CD bootstrap documentation and the parent Application (App-of-Apps)
- `.github/workflows/` — GitHub Actions workflows
- `scripts/` — Utility scripts for certificates, setup, and snapshots

---

## Prerequisites

- A Linux machine with the following tools installed:
  - Kubernetes
  - Helm
  - kubectl

---

## Quick Deployment Guide

### Step 1 — Bootstrap ArgoCD
Deploy ArgoCD.

See `central-argocd/BOOTSTRAP.md` for more details.

### Step 2 — Deploy the central ApplicationSet (App-of-Apps)
Follow `apps/README.md` to prepare Longhorn and the required secrets first, then
apply the central Application that manages the stack via the App-of-Apps pattern:

```bash
kubectl apply -f central-argocd/central-application.yaml
```

The parent does not enforce dependency ordering. ArgoCD continuously reconciles
the applications from this repository after the prerequisites are ready.

---

## Applications

- **ArgoCD**: Manages GitOps workflows
- **Argo Rollouts**: Enables blue/green deployment strategies
- **Envoy Gateway**: Kubernetes API Gateway managing HTTPRoutes
- **MetalLB**: Bare-metal load balancer
- **cert-manager**: Generates and renews TLS certificates for the cluster
- **Kubernetes Dashboard**: Basic cluster state dashboard
- **Authentik**: Identity provider (IDP) for SSO (for Grafana and argocd)
- **Harbor**: Private registry for container images
- **Kyverno**: Policy engine to enforce Harbor usage and verify image signatures
- **Prometheus**: Time-series database for Kubernetes and node metrics,
  secured with Google OAuth2 for Internet exposure
- **Grafana**: Advanced dashboards for cluster state and historical metrics
- **Apache**: HTTP server
- **Plex**: Media server for video and image storage

---

## Findings & Lessons Learned

### Traefik Gateway
The Traefik Kubernetes Gateway does not support the `BackendTLSPolicies` CRD,
which prevents TLS connections from the Gateway to backend pods.
Traefik only supports TLS termination at the frontend.

### DNS
The Bouygues BBox router does not allow modification of the primary DNS server
for security reasons.
As a result, the DNS server (Bind) must be manually configured as the primary DNS
on each machine by editing:
- `/etc/hosts` on Linux
- `C:\Windows\System32\drivers\etc\hosts` on Windows

### Bitnami discontinued Keycloak
The keycloak official helm charts points to bitnami/... but it is now bitnamilegacy/... that contains the images. Fix must be made manually on the values.yaml

### ASUS Fan Control (asusctl)
ASUS ROG laptops require `asusctl` to control fan curves on Linux. Without it, fans may not respond to thermal load.

**`asusctl` is not supported on Ubuntu.** The tool relies on kernel modules and DKMS packages that are only available for Arch Linux and Fedora. On Ubuntu, these packages are absent and the kernel module cannot be compiled, making fan curve control unavailable. 

### K3s Stop Leaves Zombie Pods
`systemctl stop k3s` does not terminate containerd processes and leaves them in a "zombie" state. Use `k3s-killall.sh` to fully cleanup pods after k3s system stopped.

