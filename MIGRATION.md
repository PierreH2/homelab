# Argo CD source: `homelab-piron-public`

## Current state

- `PierreH2/homelab-piron-public` is the public repository intended to host the
  GitOps manifests.
- `homelab-piron/homelab-private` remains a separate private copy; Argo CD is
  not configured to use it.
- The local manifests now reference the new public repository, but the changes
  are not committed or pushed. The cluster's parent Application may still be
  tracking the previous repository until it is updated.
- `ai-skills.secret.md` is ignored by Git. Do not force-add it to the public
  repository; it contains private operational details.

## Publish and switch Argo CD

The parent Application and child Applications should use
`https://github.com/PierreH2/homelab-piron-public.git` for this repository.
Third-party chart and manifest repository URLs should remain unchanged.

Review the local changes, then commit and push them to `main` on
`PierreH2/homelab-piron-public`. Verify the old repository URL is gone from the
Argo CD manifests:

```bash
rg -n 'github.com/PierreH2/homelab\.git' central-argocd apps --glob '*.yaml'
```

Once the changes are published, apply the updated parent Application from a
checkout of the new public repository. This moves the parent Application's
source; it does not require deleting and recreating its managed resources.

```bash
kubectl apply -f central-argocd/central-application.yaml
argocd app get homelab-apps
argocd app list
kubectl -n argocd get applications
```

Review Argo CD's diff and any prune/delete actions before sync; automated
pruning is enabled on the parent. Keep Application names and paths unchanged
so Argo CD updates the existing Applications instead of deploying a second
set. Confirm the parent and child Applications are healthy and synced before
considering the source migration complete.

Because the repository is public, Argo CD can fetch it over HTTPS without a
GitHub App. If the source is made private later, configure private-repository
credentials before changing the Application URL.

## Self-hosted runner

The runner is repository-scoped. Its `RunnerDeployment` and autoscaler now
refer to `PierreH2/homelab-piron-public`; verify the controller's authentication
secret and workflow permissions before relying on it. Its Kubernetes service
account currently has `cluster-admin`, so keep runner workflows restricted and
do not reuse Argo CD credentials for runner authentication.

## Notes

- The private organization copy does not automatically receive changes made to
  the public repository.
- GitHub warned that two Terraform provider binaries under `.terraform/`
  exceed its recommended 50 MB file size. Remove them from tracking and ignore
  `.terraform/` in a separate cleanup.
