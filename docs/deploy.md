# Deploying akisok-agent

Python image used for:

- **Admin UI** Deployment `akisok-admin` at http://192.168.2.245:8001 (Cilium LoadBalancer IP)
- **Pipeline** CronJob `akisok-pipeline` at 08:00 America/Toronto

Argo CD deploys both from **homelab-gitops** `apps/akisok` (namespace `akisok`, shared with
akisok-site). This repo builds the image and commits its tag there. It has no cluster credentials.
Approve in the admin UI still git-pushes MDX to `kere-sifon/akisok-site`; that repo's pipeline
rebuilds and promotes the site.

```
push to main ──► censcan (source scans)
                   └─ homelab-k8s runner (LAN)
                        ├─ docker buildx --pull --platform linux/amd64 --push  (tag = github.sha)
                        ├─ censcan container scan of that tag
                        └─ promote (GitHub-hosted): commit the akisok-agent newTag to apps/akisok
                             └─ Argo CD rolls out akisok-admin; the next CronJob run uses the new image
```

This repo is **public**, so it cannot call homelab-gitops's private `bump-image.yml`. The promote
job inlines the same steps; keep them in step with that file. A manual run with a `tag` input
promotes an existing image without rebuilding.

| Thing | Value |
| --- | --- |
| Image | `nexus-lan.keresifon.com/docker-hosted/akisok-agent:<commit sha>` |
| Manifests | homelab-gitops `apps/akisok` (`admin*.yaml`, `cronjob-pipeline.yaml`) |
| Admin UI | http://192.168.2.245:8001 (LAN); https://akisok-admin.keresifon.com behind Cloudflare Access |
| Secrets (not in git) | `akisok-agent-env`, `akisok-git-ssh`, `nexus-pull` (shared with akisok-site) |

## GitHub secrets

| Secret | What it is |
| --- | --- |
| `NEXUS_PUSH_USER` / `NEXUS_PUSH_PASSWORD` | Nexus user with push (and pull) on `docker-hosted`; also used by the image scan |
| `GITOPS_APP_CLIENT_ID` / `GITOPS_APP_PRIVATE_KEY` | homelab-gitops-bump app. **Org** secrets; this repo must be in their selected repositories |

## Cluster secrets (from the Mac)

Argo does not manage these, and `prune` is off, so they are never deleted by a sync.

```bash
make secrets       # .env -> akisok-agent-env, then restart the admin UI
make git-ssh       # ~/.config/akisok/id_ed25519 -> akisok-git-ssh (only if deploy keys are used)
make pull-secret   # nexus-pull (k8s-pull password from the nexus-k8s-pull Keychain item)
```

`.env` must include Mongo, Tavily, AWS keys, Cloudinary and `GIT_TOKEN` (fine-grained PAT,
Contents read and write on `kere-sifon/akisok-site` only; deploy keys are disabled there). It can
keep `CONTENT_REPO_PATH=/content/akisok-site`; the entrypoint clones there.

## Changing manifests, rollback

Edit `apps/akisok` in homelab-gitops (schedule, resources, env). `kubectl edit` is undone by Argo.
To roll back a release, revert the `akisok: akisok-agent <sha>` commit in homelab-gitops.

Run the pipeline now:

```bash
kubectl -n akisok create job pipeline-$(date +%H%M) --from=cronjob/akisok-pipeline
kubectl -n akisok logs -f job/pipeline-$(date +%H%M)
```

## Cloudflare Tunnel and Access

`akisok-admin.keresifon.com` → `http://192.168.2.245:8001`. The app has no login, so keep a Zero
Trust Access application on that hostname (allow your email).

## Retiring the Mac LaunchAgent

Once a CronJob run has succeeded (`kubectl -n akisok get cronjob,jobs`), run `make uninstall-mac-cron`.

## Troubleshooting

- **Build never starts**: no runner with the `homelab-k8s` label is online for this repo.
- **`client-id` input must be set** in `promote`: this repo is not in the selected repositories of the
  `GITOPS_APP_*` org secrets.
- **Tag committed but nothing changed**: check `akisok` in Argo (https://argocd.k8s.keresifon.com).
- **`CreateContainerConfigError`**: `akisok-agent-env` or `akisok-git-ssh` is missing.
- **`ImagePullBackOff`**: `nexus-pull` is missing or wrong (`make pull-secret`).
