# Argo CD and Argo Rollouts cheatsheet

Every concept the [lab guide](gitops-lab.md) uses, in one line, plus the commands grouped by task. The "Lab" column is the exercise where you see it.

## Concepts in one line each

| Concept | One line | Lab |
|---|---|---|
| GitOps | Desired state in Git; an agent in the cluster pulls and applies it; changes go through commits | all |
| Pull vs push | Argo CD (inside) pulls from Git; a push pipeline (outside) needs cluster credentials | 3 |
| Application | Source (repo, path, revision) + destination (cluster, namespace) + sync policy + project | 2 |
| Refresh / hard refresh | Re-compare Git and cluster / also clear the rendered-manifest cache | 3 |
| Sync | Apply the desired state now (an *operation*) | 2 |
| Polling / webhook | Argo CD checks Git about every 3 min; a webhook triggers it at once | 3 |
| Sync status | Synced / OutOfSync: does the cluster match Git? | 2, 7 |
| Health status | Healthy, Progressing, Degraded, Suspended, Missing, Unknown: does it work? | 7 |
| Last Sync (operation state) | Running / Succeeded / Failed: what the last apply did; can disagree with sync status | 8 |
| Auto-sync | Apply new Git commits by itself | 3 |
| Self-heal | Revert changes made in the cluster, recreate deleted objects | 4 |
| Prune | Delete objects removed from Git (off by default); `Prune=false` protects one object | 5 |
| Rollback | GitOps way: `git revert`. `argocd app rollback` only with auto-sync off | 6 |
| `progressDeadlineSeconds` | Time before a stuck Deployment counts as Degraded (default 600 s) | 7 |
| Sync phases | PreSync → Sync → PostSync (SyncFail on failure, PostDelete after delete) | 8 |
| Sync wave | `argocd.argoproj.io/sync-wave: "N"`; lowest first, inside each phase | 8, 11 |
| Hook | A resource (usually a Job) run at a phase: `argocd.argoproj.io/hook: PreSync` | 8 |
| Hook delete policy | `BeforeHookCreation` (default), `HookSucceeded`, `HookFailed` | 8 |
| Hooks and diff | Hooks are left out of the comparison: changing only a hook triggers no auto-sync | 8 |
| Retry | `syncPolicy.retry` (limit, backoff); a failing hook gets retried | 8 |
| ignoreDifferences | Ignore fields another controller owns (HPA `replicas`, webhook `caBundle`) | 9 |
| RespectIgnoreDifferences | Also leave ignored fields alone during a sync | 9 |
| Server-side apply | API server tracks field owners; needed for CRDs over the 256 KiB annotation limit | 1, 14 |
| CreateNamespace | Sync option: create the destination namespace (needs `Namespace` allowed in the project) | 2 |
| Finalizer | `resources-finalizer.argocd.argoproj.io`: deleting the app deletes its resources | 10 |
| Cascade delete | Default for `argocd app delete`; `--cascade=false` keeps the workloads | 10 |
| Resource tracking | Argo CD marks each managed object (3.x: `argocd.argoproj.io/tracking-id` annotation) | 10 |
| SharedResourceWarning | Two apps claim the same object; keep one owner | 10 |
| App of apps | A root Application that deploys a folder of Application manifests | 10 |
| AppProject | Guardrail: allowed source repos, destinations, cluster-scoped kinds; plus roles and sync windows | 11, 13 |
| ApplicationSet | Template + generator → one Application per item; owns what it generates | 12 |
| Generators | list, git (directories / files), cluster, matrix, merge, pullRequest, scmProvider | 12 |
| Helm source | Argo CD runs `helm template`; no Helm release, so no `helm rollback` | 13 |
| valuesObject | Inline chart values as YAML; overrides `values` and `valueFiles` | 13 |
| Kustomize overlay | Base + per-environment patches; check with `kubectl kustomize` | 0, 12 |
| Rollout | Argo Rollouts' Deployment replacement with canary / blue-green steps | 14, 15 |
| Canary steps | `setWeight`, `pause: {}` (until promoted), `pause: {duration: 30s}`, analysis | 15 |
| Promote / abort | Go to the next step / send everything back to stable (Degraded until Git is fixed) | 15 |
| Suspended | Argo CD's health for a paused rollout | 15 |
| AnalysisTemplate | Metric query (e.g. Prometheus success rate) that promotes or aborts automatically | 15 |
| Traffic split without a router | Weight = share of pods (20% of 5 = 1 pod); a mesh or ingress gives exact percentages | 15 |

---

## Commands

### Cluster (kind)
```bash
kind create cluster --name lab
kind get clusters
docker stop lab-control-plane          # pause; state survives
docker start lab-control-plane         # resume
kind delete cluster --name lab
kubectl config use-context kind-lab
```

### Install and log in to Argo CD
```bash
kubectl create namespace argocd
kubectl apply -n argocd --server-side --force-conflicts -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd get pods
kubectl -n argocd port-forward svc/argocd-server 8080:443        # leave running
argocd admin initial-password -n argocd
argocd login localhost:8080 --username admin --insecure
argocd account update-password
kubectl -n argocd delete secret argocd-initial-admin-secret
export ARGOCD_OPTS='--port-forward-namespace argocd'              # CLI opens its own port-forward
```

### Applications
```bash
argocd app create <app> --repo <url> --path <dir> --dest-server https://kubernetes.default.svc --dest-namespace <ns> --sync-option CreateNamespace=true
argocd app list
argocd app get <app>                     # status, conditions, resources
argocd app get <app> --refresh           # re-check Git now
argocd app get <app> --hard-refresh      # also clear the manifest cache
argocd app get <app> -o yaml             # the full Application object
argocd app diff <app>                    # what a sync would change
argocd app sync <app>
argocd app history <app>
argocd app rollback <app> <history-id>   # only with auto-sync off
argocd app terminate-op <app>            # stop a running or retrying sync
argocd app delete <app> --yes            # cascades: deletes resources too
argocd app delete <app> --cascade=false  # keep the workloads
```

### Sync policy
```bash
argocd app set <app> --sync-policy automated
argocd app set <app> --self-heal
argocd app set <app> --auto-prune
argocd app set <app> --sync-policy none                              # back to manual
argocd app set <app> --sync-policy automated --self-heal --auto-prune
```
```yaml
syncPolicy:
  automated: {prune: true, selfHeal: true}
  syncOptions: [CreateNamespace=true, RespectIgnoreDifferences=true]
  retry: {limit: 3, backoff: {duration: 5s, factor: 2, maxDuration: 3m}}
```

### Annotations worth knowing
```yaml
argocd.argoproj.io/sync-wave: "-1"
argocd.argoproj.io/hook: PreSync                       # Sync, PostSync, SyncFail, PostDelete
argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
argocd.argoproj.io/sync-options: Prune=false           # or Delete=false
argocd.argoproj.io/compare-options: ServerSideDiff=true
```

### ignoreDifferences
```yaml
spec:
  ignoreDifferences:
    - group: apps
      kind: Deployment
      jsonPointers: [/spec/replicas]
    # or: jqPathExpressions: ['.webhooks[]?.clientConfig.caBundle']
    # or: managedFieldsManagers: [kube-controller-manager]
```

### Projects, repos, ApplicationSets
```bash
argocd proj list
argocd proj get <project>
argocd proj add-source <project> <repo-url>
argocd proj add-destination <project> https://kubernetes.default.svc '<ns-glob>'
argocd proj allow-cluster-resource <project> '' Namespace
argocd repo list
argocd repo add <url> --username <user> --password <token>          # private repo
kubectl -n argocd get applicationsets
kubectl -n argocd describe applicationset <name>                     # conditions, errors
kubectl -n argocd logs deploy/argocd-applicationset-controller --tail=50
kubectl -n argocd logs deploy/argocd-repo-server --tail=50           # render errors
```

### Argo Rollouts
```bash
kubectl create namespace argo-rollouts
kubectl apply --server-side --force-conflicts -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
kubectl argo rollouts version
kubectl argo rollouts get rollout <r> -n <ns> --watch
kubectl argo rollouts promote <r> -n <ns>
kubectl argo rollouts promote <r> -n <ns> --full     # skip remaining steps
kubectl argo rollouts abort <r> -n <ns>
kubectl argo rollouts retry rollout <r> -n <ns>
kubectl argo rollouts dashboard                      # http://localhost:3100
```

### Everyday checks
```bash
kubectl kustomize apps/podinfo/overlays/dev          # render like Argo CD does
kubectl -n <ns> get pods -w                          # -w watches one kind only
kubectl -n <ns> logs job/<job>
helm list -A                                         # empty for Argo CD Helm apps
curl -s localhost:9898 | grep message                # podinfo's message
git revert HEAD --no-edit && git push                # the GitOps rollback
```

---

## Status combinations and what they mean

| You see | It means | Do |
|---|---|---|
| OutOfSync + Missing | Never synced | Sync (or wait for auto-sync) |
| OutOfSync, stays that way | Auto-sync off, a sync failed, or something keeps changing a field | `argocd app diff`, check Last Sync, `ignoreDifferences` |
| Synced + Degraded | Applied fine, but not working (bad image, crash loop, deadline passed) | Look at pods; fix in Git and revert |
| Synced + Progressing | Rollout still going | Wait |
| Suspended | Paused canary or other intentional pause | Promote or abort |
| Unknown | Repo or render error | `argocd repo list`, app conditions, repo-server logs |
| Last Sync "Syncing" for minutes, hook recreated | A failing hook being retried | Read the Job log; push a fix or `terminate-op` |
| "not permitted in project" | AppProject blocks the repo, destination or kind | Fix the app, or change the project through review |
