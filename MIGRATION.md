# Migration to `homelab-private`

## Current state

- `PierreH2/homelab-private` is a private copy of the published Git history.
- `PierreH2/homelab` remains public, as requested. Making the copy private does
  not make the original or its history private.
- No Argo CD configuration or cluster resources have been changed yet.
- The local, uncommitted `README.md` edit and ignored `ai-skills.secret.md` were
  not copied.

The copy also contains the existing Git history. If credentials were ever
committed, revoke them; deleting them from the latest files is not sufficient.

## 1. Create a GitHub App for Argo CD

1. In GitHub, open **Settings → Developer settings → GitHub Apps → New GitHub
   App**.
2. Choose a name and homepage. Argo CD uses server-to-server authentication, so
   no user callback URL is needed. Disable the webhook unless you plan to
   configure one; Argo CD can poll the repository.
3. Grant only **Repository permissions → Contents: Read-only**. Metadata
   read-only is required automatically. Do not grant write access.
4. Install the App on your account and select only `homelab-private`.
5. Record the App ID and installation ID, then generate and download a private
   key. Store the key outside the repository and restrict local access (for
   example, `chmod 600 <key-file>`). Never commit it or paste it into a manifest
   tracked by Git.

In the Argo CD UI, go to **Settings → Repositories → Connect Repo**, select
HTTPS and GitHub App authentication, then enter:

- Repository URL: `https://github.com/PierreH2/homelab-private.git`
- App ID and installation ID
- The private key contents

Save and confirm that the connection test succeeds. Keep the key only in
Argo CD's repository credentials.

## 2. Point the Applications at the private copy

The current parent Application and child Applications still reference
`https://github.com/PierreH2/homelab.git`. In a branch of `homelab-private`,
change only those internal repository URLs to
`https://github.com/PierreH2/homelab-private.git`, preserving third-party chart
and manifest repositories. This includes
`central-argocd/central-application.yaml` and the `repoURL` entries in
`apps/*/application.yaml` (including multi-source Applications).

Before applying the change, search the YAML manifests and confirm that no
internal source still points to the old repository:

```bash
rg -n 'github.com/PierreH2/homelab(\.git)?' --glob '*.yaml'
```

Review the matches: references in documentation may intentionally mention the
old public repository.

Commit and push the URL changes to `main` on `homelab-private`. From a checkout
of that repository, apply the updated parent Application:

```bash
kubectl apply -f central-argocd/central-application.yaml
```

Then verify that the parent and child Applications can fetch the private repo
and become healthy/synced before relying on the new source:

```bash
argocd app get homelab-apps
argocd app list
kubectl -n argocd get applications
```

Keep the old repository available during the cutover. Review Argo CD's diff and
any prune/delete actions before approving sync; the parent Application has
automated pruning enabled. The Application names and paths should remain
unchanged so Argo CD updates the existing Applications rather than deploying a
second set.

## 3. Check the self-hosted runner separately

The runner configuration is tied to `PierreH2/homelab`, and its Kubernetes
service account currently has `cluster-admin`. Before expecting workflows from
`homelab-private` to run, update the runner's repository binding and verify its
controller authentication secret and permissions. Do not broaden permissions
for the Argo CD GitHub App to solve runner authentication.

## Notes

- The initial push succeeded, but GitHub warned that two Terraform provider
  binaries under `.terraform/` exceed its recommended 50 MB file size. They
  should not be committed; remove them from tracking and ignore `.terraform/`
  in a separate cleanup.
- The public `homelab` repository remains a separate copy, not a GitHub fork.
  Changes to `homelab-private` will not automatically update it.
