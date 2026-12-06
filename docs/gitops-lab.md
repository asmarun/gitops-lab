# GitOps lab: Argo CD and Argo Rollouts on kind

Fifteen hands-on exercises on a local Kubernetes cluster. You change things **in Git**, and Argo CD makes the cluster match. By the end you will have seen, not just read about: sync, drift and self-heal, prune, rollback, health, sync waves and hooks, `ignoreDifferences`, app of apps, AppProjects, ApplicationSets, Helm sources and canary releases with Argo Rollouts.

| Part | Exercises | Time |
|---|---|---|
| [0. Setup](#part-0-setup) | Tools, your copy of the repo, cluster | 30 min |
| [A. One application](#part-a-one-application-exercises-19) | 1 to 9 | 1.5 h |
| [B. Many applications, with guardrails](#part-b-many-applications-with-guardrails-exercises-1013) | 10 to 13 | 1 h |
| [C. Progressive delivery](#part-c-progressive-delivery-exercises-1415) | 14 to 15 | 45 min |
| [D. Break-fix drills](#part-d-break-fix-drills) | D1 to D6 | 30 min |

Quick reference while you work: [cheatsheet.md](cheatsheet.md). Practising again later: [Practise again](#practise-again).

---

## How the exercises work

Every exercise has the same shape:

1. **The idea:** the concept in a few plain sentences.
2. **Numbered steps:** one command per block, so you can run each one and watch what it does.
3. **What you should see:** so you know it worked.
4. **Check yourself, aloud:** questions to answer out loud before you open the folded answers.
5. **Done when:** a clear finish line.

**One rule for the whole lab:** change things in Git, not with `kubectl`. The only `kubectl` changes are the ones meant to show drift.

Run every `git` command from the root of your copy of the repo. Suggested commit messages start with `exN:` so your history shows which exercise each change belongs to.

---

## Part 0. Setup

### 0.1 Tools

You need Docker (Docker Desktop with 6 to 8 GB memory works), `git`, `kubectl`, `helm`, `kind`, the `argocd` CLI and the Argo Rollouts `kubectl` plugin.

macOS with Homebrew:
```bash
brew install kind argocd helm kubectl
```
```bash
brew install argoproj/tap/kubectl-argo-rollouts
```

If the last one fails (for example "Command Line Tools are too outdated"), download the plugin binary from the [Rollouts installation page](https://argo-rollouts.readthedocs.io/en/stable/installation/). Pick the file for your machine: `uname -m` prints `arm64` on Apple Silicon (use `darwin-arm64`) or `x86_64` (use `darwin-amd64`; on Linux, `linux-amd64`).
```bash
curl -LO https://github.com/argoproj/argo-rollouts/releases/latest/download/kubectl-argo-rollouts-darwin-arm64
```
```bash
chmod +x ./kubectl-argo-rollouts-darwin-arm64 && sudo mv ./kubectl-argo-rollouts-darwin-arm64 /usr/local/bin/kubectl-argo-rollouts
```

Check everything:
```bash
kind version && argocd version --client && helm version && kubectl argo rollouts version
```

### 0.2 Your copy of the repo

Argo CD pulls from Git, so it needs a repo **you** can push to.

1. **Fork** this repo on GitHub, keep it **public** (Argo CD can then read it without credentials; nothing in it is secret), and clone your fork.
2. Point the manifests at your fork. The script reads your `origin` remote:
```bash
./scripts/set-repo-url.sh
```
```bash
git add -A && git commit -m "point manifests at my fork" && git push
```
3. Save your repo URL for later commands:
```bash
export REPO=$(awk '/repoURL:/ {print $2; exit}' bootstrap/root-app.yaml) && echo $REPO
```

### 0.3 What is in the repo

```text
apps/
  podinfo/base/            Deployment, Service; ConfigMap and PreSync Job are commented out in kustomization.yaml
  podinfo/overlays/dev     namespace podinfo-dev, 1 replica, message "dev"
  podinfo/overlays/prod    namespace podinfo-prod, 3 replicas, message "prod"
  rollouts-demo/           Rollout + Service (exercise 15)
argocd-apps/               watched by the root app; starts empty (.gitkeep only)
bootstrap/root-app.yaml    the only manifest you ever apply by hand (exercise 10)
later/argocd-apps/         Argo CD manifests waiting for their exercise; you move each one into argocd-apps/
scripts/                   set-repo-url.sh, reset-lab.sh
```

Files for later exercises are already in the repo but switched off, either commented out in a `kustomization.yaml` or parked in `later/`. Switching one on is part of the exercise.

Check the dev overlay renders (Argo CD renders it the same way):
```bash
kubectl kustomize apps/podinfo/overlays/dev
```

### 0.4 Cluster

```bash
kind create cluster --name lab
```
```bash
kubectl get nodes
```
Wait for `Ready`.

> [!TIP]
> **Stopping and resuming.** A kind cluster is one Docker container, and its state survives a stop. Stop: `docker stop lab-control-plane`. Resume: start Docker, then `docker start lab-control-plane`, wait for `kubectl -n argocd get pods` to show all `Running`, restart the Argo CD port-forward and run `argocd login` again (exercise 1, steps 3 and 4).

---

## Part A. One application (exercises 1–9)

### Exercise 1. Install Argo CD and meet its components

**The idea:** Argo CD is a set of controllers running *inside* the cluster. Know what each pod does and you can explain the whole architecture.

**1. Install.**
```bash
kubectl config use-context kind-lab
```
```bash
kubectl create namespace argocd
```
```bash
kubectl apply -n argocd --server-side --force-conflicts -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```
```bash
kubectl -n argocd rollout status deploy/argocd-server
```
```bash
kubectl -n argocd get pods
```
Why the flags (from the official [Getting Started](https://argo-cd.readthedocs.io/en/stable/getting_started/)):
- `--server-side` is **required**. Some CRDs are bigger than the 256 KiB annotation limit that a plain (client-side) `kubectl apply` runs into.
- `--force-conflicts` lets the apply take over fields owned by another tool. Safe on a fresh install, and needed for upgrades.
- `stable` is fine for a lab. In production, pin a version tag.

**2. Name each pod's job** before reading the table:

| Pod | Job |
|---|---|
| `argocd-server` | API server behind the UI, the CLI and webhooks |
| `argocd-repo-server` | clones Git and renders manifests (Kustomize, Helm) |
| `argocd-application-controller` | the reconcile loop: compares Git with the cluster and syncs. A StatefulSet |
| `argocd-applicationset-controller` | generates Applications from templates (exercise 12) |
| `argocd-redis`, `argocd-dex-server`, `argocd-notifications-controller` | cache, single sign-on, notifications |

**3. Open the UI.** Run the port-forward in its own terminal tab and leave it running:
```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

**4. Log in.** In another tab:
```bash
argocd admin initial-password -n argocd
```
```bash
argocd login localhost:8080 --username admin --insecure
```
Paste the password when asked. Open https://localhost:8080 and accept the self-signed certificate (that is also why the CLI needs `--insecure`).

**5. Optional good habit:** change the password, then delete the clear-text bootstrap secret. Changing the password ends your CLI session, so log in again afterwards.
```bash
argocd account update-password
```
```bash
kubectl -n argocd delete secret argocd-initial-admin-secret
```

**Done when:** all pods are `Running`, the UI opens, and `argocd app list` prints an empty table without errors.

---

### Exercise 2. First Application, synced by hand

**The idea:** an **Application** ties a *source* (repo, path, revision) to a *destination* (cluster, namespace), plus a *sync policy*. With no sync policy, Argo CD only **detects** differences. A person or a pipeline has to press sync.

**1. Create it.** The default policy is manual.
```bash
argocd app create podinfo-dev --repo $REPO --path apps/podinfo/overlays/dev --dest-server https://kubernetes.default.svc --dest-namespace podinfo-dev --sync-option CreateNamespace=true
```

**2. See what Argo CD detects.**
```bash
argocd app get podinfo-dev
```
Expect **OutOfSync** and **Missing**: Git describes a Deployment and a Service that don't exist yet.
```bash
argocd app diff podinfo-dev
```
It prints what a sync would create, like a `terraform plan`.

**3. Sync.**
```bash
argocd app sync podinfo-dev
```
```bash
argocd app get podinfo-dev
```
Now **Synced / Healthy**. In the UI, the resource tree shows the Service and Deployment → ReplicaSet → Pod. Argo CD also created the `podinfo-dev` namespace (`CreateNamespace=true`).

**4. Open the app.** In its own tab:
```bash
kubectl -n podinfo-dev port-forward svc/podinfo 9898:9898
```
http://localhost:9898 shows podinfo with the message **dev**, which comes from the dev overlay patching the base. From another tab you can also run `curl -s localhost:9898 | grep message`.

**Check yourself, aloud:**
1. Why was health "Missing" before the sync, and what would "Degraded" mean instead?
2. What was the only thing that changed the cluster here?
3. What does `CreateNamespace=true` do, and why will exercise 11 need `Namespace` in the AppProject's allow-list because of it?

<details><summary>Answers</summary>

1. Missing: the objects don't exist yet. Degraded: they exist but aren't working (failed rollout, crash loop).
2. Your manual `argocd app sync`. Exercise 3 hands that job to Git.
3. Argo CD creates the destination namespace before applying. A Namespace is cluster-scoped, so a project must allow that kind explicitly.
</details>

**Done when:** `podinfo-dev` is Synced / Healthy and the page shows "dev".

---

### Exercise 3. Auto-sync: Git is the trigger

**The idea:** pull-based delivery. Argo CD watches the repo and applies changes itself, so no pipeline needs credentials for the cluster.

**1. Turn on auto-sync.**
```bash
argocd app set podinfo-dev --sync-policy automated
```

**2. Change the app in Git.** In `apps/podinfo/overlays/dev/kustomization.yaml`, change `value: "dev"` to `value: "dev v2"`, then:
```bash
git add -A && git commit -m "ex3: dev message v2" && git push
```

**3. Watch it deploy.** Argo CD checks Git about every 3 minutes. Skip the wait with a refresh:
```bash
argocd app get podinfo-dev --refresh
```
```bash
kubectl -n podinfo-dev get pods -w
```
Expect a rolling update: a new pod starts, the old one terminates. Ctrl+C to stop watching. Restart the podinfo port-forward (its pod is gone), and the page says **dev v2**.

**4. Look at the history.**
```bash
argocd app history podinfo-dev
```
Each entry is tied to a Git commit. You'll use this in exercise 6.

**Check yourself, aloud:**
1. Nothing outside the cluster touched the Deployment. What did, and where does it get its permission?
2. Why does production add a Git webhook, and what do you give up without one?
3. Why is a few seconds of "OutOfSync" after a push normal and not an alert?

<details><summary>Answers</summary>

1. The application controller, using its own ServiceAccount inside the cluster. No external system holds cluster credentials.
2. A webhook starts the sync within seconds. Without one you wait up to about 3 minutes, and every app polls Git on a timer.
3. The change is detected before the sync finishes. OutOfSync only matters if it stays that way.
</details>

**Done when:** the page shows **dev v2** and `argocd app history` has two entries.

---

### Exercise 4. Self-heal: drift gets reverted

**The idea:** auto-sync reacts to changes **in Git**. **Self-heal** reacts to changes **in the cluster**. With both on, a manual `kubectl` change is undone.

**1. Cause drift by hand.** Dev should have 1 replica:
```bash
kubectl -n podinfo-dev scale deploy/podinfo --replicas=5
```
```bash
kubectl -n podinfo-dev get pods
```

**2. See what auto-sync alone does.**
```bash
argocd app get podinfo-dev --refresh
```
Expect **OutOfSync**, and the 5 pods **stay**. Auto-sync alone does not revert live changes.

**3. Turn on self-heal and watch.**
```bash
argocd app set podinfo-dev --self-heal
```
```bash
kubectl -n podinfo-dev get deploy podinfo -w
```
Within seconds the replicas go back to 1 and the app is Synced again. Ctrl+C to stop.

**4. A second kind of drift.**
```bash
kubectl -n podinfo-dev set env deploy/podinfo PODINFO_UI_MESSAGE="hacked"
```
Argo CD rolls it back to "dev v2".

**Check yourself, aloud:**
1. What's the difference between auto-sync and self-heal?
2. A teammate wants to `kubectl edit` production to fix something fast. What happens, and what is the proper break-glass path?
3. Does self-heal also fix a *deleted* resource?

<details><summary>Answers</summary>

1. Auto-sync: Git changed, so apply it. Self-heal: the cluster changed, so put it back to match Git.
2. Self-heal reverts it within seconds. For a real emergency: turn off auto-sync on that one app (it is recorded), fix, commit the fix to Git, turn auto-sync back on.
3. Yes. A deleted managed resource is drift too, and Argo CD recreates it.
</details>

**Done when:** the replica count returned to 1 by itself and "hacked" disappeared.

---

### Exercise 5. Prune: deleting from Git deletes from the cluster

**The idea:** by default Argo CD **creates and updates**, but does not **delete** what you remove from Git. **Prune** turns on deletion. It's off by default as a safety net.

**1. Add a ConfigMap through Git.** In `apps/podinfo/base/kustomization.yaml`, uncomment `- configmap.yaml`, then:
```bash
git add -A && git commit -m "ex5: add configmap" && git push
```
```bash
argocd app get podinfo-dev --refresh
```
```bash
kubectl -n podinfo-dev get configmap podinfo-config
```
It exists.

**2. Remove it from Git.** Comment the line out again:
```bash
git add -A && git commit -m "ex5: remove configmap" && git push
```
```bash
argocd app get podinfo-dev --refresh
```
The ConfigMap **is still there**. In the resource list it is marked as needing pruning.

**3. Turn on prune.**
```bash
argocd app set podinfo-dev --auto-prune
```
```bash
kubectl -n podinfo-dev get configmap podinfo-config -w
```
It is deleted within seconds (run a refresh if not). Ctrl+C to stop.

**4. Know the escape hatch.** The annotation `argocd.argoproj.io/sync-options: Prune=false` on a resource makes prune skip it.

**Check yourself, aloud:**
1. Why is prune off by default?
2. When would you still turn it off for one resource?
3. In production, a bad merge deletes a folder from the repo and prune is on. What happens?

<details><summary>Answers</summary>

1. A mistake in Git would otherwise delete live resources. Off is the safe default.
2. For things that hold state or are expensive to recreate (PersistentVolumeClaims, namespaces): `Prune=false`.
3. Everything in that folder is deleted from the cluster. That is why Git changes are reviewed, branches are protected, and critical objects get the annotation.
</details>

**Done when:** you saw the ConfigMap survive removal from Git, then disappear once prune was on.

---

### Exercise 6. Two ways to roll back

**The idea:** the GitOps way to roll back is a **revert commit**. Argo CD also has its own rollback, but it only works with auto-sync **off**, and it leaves the cluster out of step with Git.

**Part 1. The GitOps way**

**1. Ship a bad release.** Change the dev message to `"bad release"`, then:
```bash
git add -A && git commit -m "ex6: bad release" && git push
```
```bash
argocd app get podinfo-dev --refresh
```
```bash
curl -s localhost:9898 | grep message
```

**2. Roll back with Git.**
```bash
git revert HEAD --no-edit && git push
```
```bash
argocd app get podinfo-dev --refresh
```
"dev v2" is back, and the rollback itself is in Git history (`git log --oneline -3`).

**Part 2. The Argo CD way**

**3. Look at the deploy history.**
```bash
argocd app history podinfo-dev
```
Note the ID of the row for the "bad release" commit (match its revision with `git log`).

**4. Try to roll back to it.**
```bash
argocd app rollback podinfo-dev <ID>
```
Expect an **error**: rollback is not allowed while auto-sync is on.

**5. Turn auto-sync off and try again.**
```bash
argocd app set podinfo-dev --sync-policy none
```
```bash
argocd app rollback podinfo-dev <ID>
```
It works: the page says "bad release" again, and the app is **OutOfSync** with Git.

**6. Put the normal policy back.**
```bash
argocd app set podinfo-dev --sync-policy automated --self-heal --auto-prune
```
```bash
argocd app get podinfo-dev --refresh
```
The app syncs back to Git.

**Check yourself, aloud:**
1. Why is `git revert` the better rollback?
2. Why does Argo CD refuse its own rollback when auto-sync is on?
3. When might you still use `argocd app rollback`?

<details><summary>Answers</summary>

1. Git stays the single source of truth, and the rollback is reviewed, recorded and repeatable.
2. Auto-sync would immediately apply Git again and undo the rollback.
3. As an emergency lever to stop damage in seconds, followed by a proper revert commit.
</details>

**Done when:** you rolled back both ways and the app is Synced with auto-sync, self-heal and prune all on.

---

### Exercise 7. Health is not sync

**The idea:** **sync status** answers "does the cluster match Git?". **Health status** answers "does it work?". An app can be Synced and Degraded at the same time.

**1. Break the image on purpose.** In `apps/podinfo/base/deployment.yaml`, set the image to `ghcr.io/stefanprodan/podinfo:does-not-exist`, then:
```bash
git add -A && git commit -m "ex7: break image" && git push
```
```bash
argocd app get podinfo-dev --refresh
```

**2. Watch the pods.**
```bash
kubectl -n podinfo-dev get pods -w
```
A new pod gets stuck in `ErrImagePull` / `ImagePullBackOff`. The **old pod keeps running**, so there is no outage.

**3. Read what Argo CD tells you.** After about 60 seconds (`progressDeadlineSeconds: 60` in the Deployment):
```bash
argocd app get podinfo-dev
```
Expect **Synced** and **Degraded** together. In the UI: a green "Synced" next to a red heart.

**4. Fix it the GitOps way.**
```bash
git revert HEAD --no-edit && git push
```
```bash
argocd app get podinfo-dev --refresh
```
Back to Healthy.

**Check yourself, aloud:**
1. Synced but Degraded: what does each word tell you?
2. Why did users not notice?
3. What should you alert on, and why isn't OutOfSync enough?

<details><summary>Answers</summary>

1. Synced: the live objects match Git. Degraded: the workload isn't healthy (the rollout didn't finish).
2. A Deployment's rolling update keeps the old pods until new ones are Ready.
3. Alert on Degraded and on rollouts that stay stuck. OutOfSync says nothing about whether the app works.
</details>

**Done when:** you saw Synced and Degraded together, then Healthy after the revert.

---

### Exercise 8. Sync waves and hooks: putting things in order

**The idea:** **waves** set the order of resources inside one sync, lowest number first. **Hooks** run Jobs at fixed points: PreSync, Sync, PostSync, SyncFail. Together they handle "run the migration first, then deploy".

**1. Read the two files.**
```bash
cat apps/podinfo/base/configmap.yaml apps/podinfo/base/migrate-job.yaml
```
- The ConfigMap has `sync-wave: "-1"`, so it is applied before the Deployment and Service (wave 0 by default).
- The Job has `hook: PreSync`, so it runs before everything else. It sleeps 15 seconds so you can watch it.

**2. Turn them on.** In `apps/podinfo/base/kustomization.yaml`, uncomment `- configmap.yaml` and `- migrate-job.yaml`. Also change the dev message to `"dev v3"`, so there is a new version to roll out:
```bash
git add -A && git commit -m "ex8: waves and hook" && git push
```

**3. Watch the order.** In a second tab:
```bash
kubectl -n podinfo-dev get pods -w
```
Then:
```bash
argocd app get podinfo-dev --refresh
```
You should see the `db-migrate` pod run to `Completed` first, then the ConfigMap is created, then the new podinfo pod rolls out.

**4. Make the migration fail.** In `migrate-job.yaml`, change the command to `["sh", "-c", "echo migration failed; exit 1"]`, **and** change the dev message to `"dev v4"`:
```bash
git add -A && git commit -m "ex8: failing migration" && git push
```
```bash
argocd app get podinfo-dev --refresh
```
The sync fails at PreSync and the Deployment is **not** updated: `curl -s localhost:9898 | grep message` still says "dev v3". Read the reason:
```bash
kubectl -n podinfo-dev logs job/db-migrate
```

> [!IMPORTANT]
> **Change the message too, not only the Job.** Hook resources are left out of the sync comparison. A commit that changes *only* the hook leaves the app Synced, so auto-sync never starts a sync and the hook never runs (the Job you see is the old, completed one).

> [!NOTE]
> **A retry loop is expected here.** Argo CD retries the failed sync with growing waits: Last Sync stays "Syncing", and each attempt deletes and recreates the Job (`hook-delete-policy: BeforeHookCreation`). Sync Status is OutOfSync because the Deployment is still the old version. It ends when you push the fix (step 5), or with `argocd app terminate-op podinfo-dev`.

**5. Fix it.** Restore the original command (`echo running migration; sleep 15; echo done`) and keep "dev v4":
```bash
git add -A && git commit -m "ex8: fix migration" && git push
```
```bash
argocd app get podinfo-dev --refresh
```
The Job runs, the sync succeeds, and the page shows "dev v4".

**Check yourself, aloud:**
1. Why does a failed PreSync Job stop the rollout, and why is that what you want for a schema change?
2. What decides the order inside one sync?
3. What does `hook-delete-policy: BeforeHookCreation` do?
4. In production, would you want endless retries on a failed migration?

<details><summary>Answers</summary>

1. A failed hook fails the whole sync before the new version rolls out, so the old, working version keeps serving against the old schema.
2. Phase first (PreSync, then Sync, then PostSync), then wave number, lowest first, inside each phase.
3. It deletes the previous run of the hook Job before creating a new one, so the Job can run again on the next sync.
4. No. Set a retry limit (`syncPolicy.retry.limit`) and alert when a sync fails, so a person looks at it.
</details>

**Done when:** you saw the Job run first, a failing Job block the rollout, and the fixed Job let it through.

---

### Exercise 9. ignoreDifferences: let another controller own a field

**The idea:** in production an HPA (autoscaler) changes `replicas` with load. Self-heal sees that as drift and changes it back, and they fight forever. Tell Argo CD to ignore that one field.

**1. See the fight.** In a second tab:
```bash
kubectl -n podinfo-dev get deploy podinfo -w
```
Then act like the autoscaler:
```bash
kubectl -n podinfo-dev scale deploy/podinfo --replicas=4
```
Self-heal puts it back to 1 within seconds.

**2. Ignore `replicas`.**
```bash
kubectl -n argocd patch application podinfo-dev --type merge -p '{"spec":{"ignoreDifferences":[{"group":"apps","kind":"Deployment","jsonPointers":["/spec/replicas"]}],"syncPolicy":{"syncOptions":["CreateNamespace=true","RespectIgnoreDifferences=true"]}}}'
```
```bash
kubectl -n argocd get app podinfo-dev -o jsonpath='{.spec.ignoreDifferences}{"\n"}{.spec.syncPolicy}{"\n"}'
```
Check `automated` is still there. A merge patch replaces lists but leaves other fields alone.

**3. Try again.**
```bash
kubectl -n podinfo-dev scale deploy/podinfo --replicas=4
```
```bash
argocd app get podinfo-dev --refresh
```
Now it **stays at 4**, and the app stays Synced.

**4. Prove `RespectIgnoreDifferences` works.** Change the dev message to `"dev v5"`:
```bash
git add -A && git commit -m "ex9: dev v5" && git push
```
```bash
argocd app get podinfo-dev --refresh
```
```bash
kubectl -n podinfo-dev get deploy podinfo
```
The message changes and replicas **stay at 4**. Without `RespectIgnoreDifferences=true`, this sync would reset them to 1.

**5. Clean up.** Nothing reverts replicas now, so do it by hand:
```bash
kubectl -n podinfo-dev scale deploy/podinfo --replicas=1
```

You changed the Application with `kubectl patch`. That is drift in Argo CD's *own* settings, and it is not in Git. Part B fixes that.

**Check yourself, aloud:**
1. What are two ways to stop Argo CD fighting an HPA?
2. What does `RespectIgnoreDifferences=true` add?
3. Why is the `kubectl patch` you just ran a bad habit?

<details><summary>Answers</summary>

1. Remove `replicas` from the manifest, or ignore the field with `ignoreDifferences`.
2. Without it, a sync of other changes still overwrites the ignored field. With it, the sync leaves that field alone too.
3. The Application isn't in Git, so it can't be reviewed or recreated. Part B keeps Applications in Git.
</details>

**Done when:** replicas stayed at 4 while the app showed Synced, even through a sync of another change.

---

## Part B. Many applications, with guardrails (exercises 10–13)

### Exercise 10. App of apps: one Application that sets up everything

**The idea:** a **root Application** points at a folder of Application manifests. You apply the root once by hand, and everything else comes from Git. Rebuilding a cluster then takes one `kubectl apply`.

**1. Look at the watched folder.** `argocd-apps/` only holds `.gitkeep` (Git doesn't track empty folders). The manifests for exercises 11 to 15 wait in `later/argocd-apps/`; moving one into `argocd-apps/` is how you deploy it.
```bash
ls -a argocd-apps later/argocd-apps
```

**2. Delete the app you made by hand.** Its resources are deleted too. Exercise 12 recreates them from Git.
```bash
argocd app delete podinfo-dev --yes
```
```bash
kubectl -n podinfo-dev get all
```
Expect `No resources found`. The namespace itself stays: Argo CD created it through `CreateNamespace=true` but doesn't track it. The `kubectl patch` from exercise 9 is gone too, because it only ever lived in the cluster.

**3. Apply the root app**, the only manifest you ever apply by hand.
```bash
cat bootstrap/root-app.yaml
```
Look at `automated: {prune: true, selfHeal: true}` and the finalizer `resources-finalizer.argocd.argoproj.io` (deleting the root deletes every app it created).
```bash
kubectl apply -n argocd -f bootstrap/root-app.yaml
```
```bash
argocd app list
```
```bash
argocd app get root
```
Expect `root` Synced / Healthy with no resources yet.

**Check yourself, aloud:**
1. What is the one thing you apply by hand, and what comes from Git?
2. What does the finalizer on the root Application do?
3. Why is "Argo CD manages its own Applications" better than `argocd app create`?

<details><summary>Answers</summary>

1. Only the root Application. Projects, ApplicationSets and every other app come from `argocd-apps/`.
2. It makes deleting the root also delete the Applications (and their resources) it created, so nothing is left behind.
3. The definitions are in Git: reviewed, versioned and recreatable. A cluster rebuild takes one `kubectl apply`.
</details>

**Done when:** `argocd app list` shows only `root`, Synced / Healthy.

---

### Exercise 11. AppProject: guardrails for a team

**The idea:** an **AppProject** limits what its Applications may do: which repos they read, which clusters and namespaces they deploy to, and which cluster-wide resource kinds they may create. So far you have used the `default` project, which allows everything.

**1. Read the project.**
```bash
cat later/argocd-apps/project-lab.yaml
```
- `sourceRepos`: your repo and the podinfo Helm chart repo only.
- `destinations`: the local cluster, namespaces `podinfo-*` and `rollouts` only.
- `clusterResourceWhitelist`: only `Namespace` (needed for `CreateNamespace=true`). No ClusterRoles, no CRDs.

**2. Add an ordering annotation**, so the project exists before any app that uses it. Make the `metadata` block read:
```yaml
metadata:
  name: lab
  namespace: argocd
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
```

**3. Deploy it by moving it.**
```bash
git mv later/argocd-apps/project-lab.yaml argocd-apps/
```
```bash
git add -A && git commit -m "ex11: add lab AppProject" && git push
```
```bash
argocd app get root --refresh
```
```bash
argocd proj get lab
```
In the UI: **Settings → Projects → lab**.

**4. Bonus: self-heal covers Argo CD's own settings too.**
```bash
argocd proj add-source lab https://github.com/someone/else.git
```
Run `argocd proj get lab` again after a few seconds: the extra repo is gone, because root's self-heal reverted it. Compare with the `kubectl patch` in exercise 9, which stayed.

**Check yourself, aloud:**
1. What three things does an AppProject restrict?
2. Why is the project created in wave -1?
3. What happens if an app in this project tries to deploy to `kube-system`?
4. Why did your hand-added source disappear?

<details><summary>Answers</summary>

1. Source repos, destinations (cluster and namespace), and which cluster-scoped kinds may be created.
2. Apps that use project `lab` need it to exist first, and waves order the sync.
3. It is rejected: the destination isn't permitted in the project. Exercise 13 proves it.
4. The project now lives in Git under the root app, and the root app has self-heal on.
</details>

**Done when:** `argocd proj get lab` shows your restrictions and the hand-added source was reverted.

---

### Exercise 12. ApplicationSet: one template for every environment

**The idea:** an **ApplicationSet** is a template plus a **generator**. The generator produces a list of items, and the template creates one Application per item. Here the generator lists the folders under `apps/podinfo/overlays/`, so adding an environment means adding a folder.

**1. Read it.**
```bash
cat later/argocd-apps/appset-podinfo.yaml
```
- Generator: `git` → `directories: apps/podinfo/overlays/*`, which today gives `dev` and `prod`.
- Template: app name and namespace `podinfo-{{.path.basename}}`, project `lab`, auto-sync with prune and self-heal.

**2. Deploy it by moving it.**
```bash
git mv later/argocd-apps/appset-podinfo.yaml argocd-apps/
```
```bash
git add -A && git commit -m "ex12: add podinfo ApplicationSet" && git push
```
```bash
argocd app get root --refresh
```
```bash
argocd app list
```
Expect `root`, `podinfo-dev` and `podinfo-prod`, both in project `lab`. Then:
```bash
kubectl -n podinfo-dev get deploy podinfo
```
```bash
kubectl -n podinfo-prod get deploy podinfo
```
1 replica in dev, 3 in prod: one template, different overlays.

**3. Add an environment by adding a folder.**
```bash
cp -r apps/podinfo/overlays/dev apps/podinfo/overlays/staging
```
In `apps/podinfo/overlays/staging/kustomization.yaml`, change `namespace: podinfo-dev` to `namespace: podinfo-staging`, and the message to `"staging"`. Check it:
```bash
kubectl kustomize apps/podinfo/overlays/staging | grep -E "namespace:|value:"
```
```bash
git add -A && git commit -m "ex12: add staging" && git push
```
```bash
argocd app list
```
`podinfo-staging` appears by itself. The ApplicationSet checks Git about every 3 minutes, so give it time.

**4. Remove it again.**
```bash
git rm -r apps/podinfo/overlays/staging && git commit -m "ex12: remove staging" && git push
```
Within about 3 minutes, `podinfo-staging` disappears from `argocd app list`.

**5. Try to change a generated app.**
```bash
kubectl -n argocd label application podinfo-prod hacked=true --overwrite
```
```bash
kubectl -n argocd get application podinfo-prod --show-labels
```
Run the second command again after a few seconds: the label is gone. The ApplicationSet controller owns the apps it generates and keeps them matching the template.

**Check yourself, aloud:**
1. What does the Git directory generator give you that a hand-written Application doesn't?
2. For 20 clusters instead of 20 folders, which generator would you pick?
3. Why was your label removed?
4. What happens to the generated apps and their pods if someone deletes the ApplicationSet?

<details><summary>Answers</summary>

1. Environments become data (folders). Adding one is a commit, with no Application YAML to write.
2. The cluster generator (clusters registered in Argo CD, picked by labels such as `env=prod`), possibly combined with others in a matrix generator.
3. The ApplicationSet controller reconciles the apps it generates back to the template.
4. By default, the generated Applications are deleted, and with them their resources. `preserveResourcesOnDeletion` in the ApplicationSet's sync policy keeps the workloads running.
</details>

**Done when:** `podinfo-dev` and `podinfo-prod` are running, a new folder created an app, and removing it deleted the app.

---

### Exercise 13. Prove the guardrail works, then deploy a Helm chart

**The idea:** a guardrail you have never seen **fail** is only a claim. First break the AppProject on purpose. Then deploy a Helm chart straight from a chart repo, without copying it into your repo.

**Part 1. Break the guardrail**

**1. Create an app in project `lab` that targets `kube-system`.**
```bash
cat > argocd-apps/bad-app.yaml <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: bad-app
  namespace: argocd
spec:
  project: lab
  source:
    repoURL: $REPO
    targetRevision: HEAD
    path: apps/podinfo/overlays/dev
  destination:
    server: https://kubernetes.default.svc
    namespace: kube-system
EOF
```
```bash
git add -A && git commit -m "ex13: try to deploy to kube-system" && git push
```
```bash
argocd app get root --refresh
```
```bash
argocd app get bad-app
```
Root creates the `bad-app` object (root itself is in the `default` project), but `bad-app` shows an error condition: the destination is **not permitted in project 'lab'**. Nothing is deployed:
```bash
kubectl -n kube-system get deploy podinfo
```
Expect `NotFound`. Read the exact error wording in the CLI and in the UI.

**2. Remove it.**
```bash
git rm argocd-apps/bad-app.yaml && git commit -m "ex13: remove bad-app" && git push
```

**Part 2. A Helm chart from a chart repo**

**3. Read the Application.**
```bash
cat later/argocd-apps/podinfo-helm.yaml
```
- `repoURL` is a **Helm repository**, not Git; `chart: podinfo` pinned at `targetRevision: 6.7.0`.
- The chart's values are inline in `helm.valuesObject`. No chart files live in your repo.

**4. Deploy it.**
```bash
git mv later/argocd-apps/podinfo-helm.yaml argocd-apps/
```
```bash
git add -A && git commit -m "ex13: add helm app" && git push
```
```bash
argocd app get root --refresh
```
```bash
argocd app get podinfo-helm --refresh
```
```bash
kubectl -n podinfo-helm get pods
```
Two pods, Synced / Healthy.

**5. The key observation.**
```bash
helm list -A
```
**No** release. Argo CD uses Helm only to render the chart (`helm template`) and applies the result as plain manifests.

**6. Check the message.**
```bash
kubectl -n podinfo-helm port-forward svc/podinfo-helm 9899:9898
```
```bash
curl -s localhost:9899 | grep message
```
Expect "from helm". If the Service has another name, `kubectl -n podinfo-helm get svc` shows it.

**Check yourself, aloud:**
1. How would you stop a team deploying into another team's namespace?
2. Why does `helm list` show nothing, and what does that mean for `helm rollback`?
3. Where is the source of truth for a Helm-sourced app, and how do you upgrade the chart?
4. The bad Application object was created even though its destination was forbidden. Why, and what else stops a team creating apps in someone else's project?

<details><summary>Answers</summary>

1. One AppProject per team, with an explicit `destinations` allow-list.
2. Argo CD uses Helm only to render. There is no Helm release object, so `helm rollback` doesn't apply; you roll back in Git.
3. Git: the chart version and values in the Application. Upgrading is a commit that changes `targetRevision`.
4. The root app is in `default`, which may create any Application; the project check happens when `bad-app` itself is reconciled. Argo CD RBAC (and project roles) decides who may create apps in which project.
</details>

**Done when:** you saw the "not permitted in project" error, and `podinfo-helm` is Healthy with no Helm release.

---

## Part C. Progressive delivery (exercises 14–15)

### Exercise 14. Install Argo Rollouts

**The idea:** the Rollouts controller adds a `Rollout` kind. It replaces a Deployment and moves a new version in steps (a canary), with pauses and checks. Argo CD deploys a Rollout like any other resource.

**1. Install the controller** (cluster-wide install from the [installation docs](https://argo-rollouts.readthedocs.io/en/stable/installation/)):
```bash
kubectl create namespace argo-rollouts
```
```bash
kubectl apply --server-side --force-conflicts -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
```
```bash
kubectl -n argo-rollouts rollout status deploy/argo-rollouts
```

> [!WARNING]
> **Use `--server-side`.** A plain `kubectl apply` fails on the `rollouts` and `analysisruns` CRDs with `metadata.annotations: Too long: may not be more than 262144 bytes`. Client-side apply copies the whole object into an annotation, and these CRDs are bigger than the limit. If you already ran it without the flag, just run it again with the flag.

**2. Check the CRDs and the plugin.**
```bash
kubectl get crd | grep argoproj.io
```
You should see `rollouts`, `analysistemplates`, `analysisruns` and `experiments` next to Argo CD's CRDs.
```bash
kubectl argo rollouts version
```

Worth knowing: `install.yaml` is cluster-wide (CRDs plus a controller watching every namespace). `namespace-install.yaml` needs only namespace rights but doesn't include the CRDs. In production, pin a version and install it through an Argo CD Application.

**Check yourself, aloud:**
1. What does a Rollout give you that a Deployment's rolling update doesn't?
2. How would you manage this controller in production?

<details><summary>Answers</summary>

1. Steps with weights, pauses (manual or timed), automated analysis on metrics, and a one-command abort back to the stable version.
2. Pinned version, installed by an Argo CD Application in Git, upgraded by a reviewed commit.
</details>

**Done when:** the controller pod is Running and the plugin prints a version.

---

### Exercise 15. A canary release through Git

**The idea:** a canary sends the new version to a few pods first, **pauses**, and continues only when someone (or a metric) promotes it. This lab has no traffic router (no service mesh or ingress controller), so the split is approximate: 20% of 5 replicas is 1 canary pod, and the Service spreads requests evenly across all pods.

**1. Read the files.**
```bash
cat apps/rollouts-demo/rollout.yaml
```
5 replicas, image `argoproj/rollouts-demo:blue`, steps: 20% → pause until promoted → 60% → wait 30 s → 100%.

**2. Deploy it by moving the Application.**
```bash
git mv later/argocd-apps/rollouts-demo.yaml argocd-apps/
```
```bash
git add -A && git commit -m "ex15: add rollouts-demo" && git push
```
```bash
argocd app get root --refresh
```
```bash
argocd app get rollouts-demo --refresh
```
Wait for Healthy (`kubectl -n rollouts get pods` shows 5 Running). Then, each in its own tab:
```bash
kubectl argo rollouts dashboard
```
```bash
kubectl -n rollouts port-forward svc/rollouts-demo 8081:80
```
Dashboard: http://localhost:3100. Demo app: http://localhost:8081, a grid of **blue** squares (one per request).

**3. Start a canary from Git.** In `apps/rollouts-demo/rollout.yaml`, change the image to `argoproj/rollouts-demo:yellow`:
```bash
git add -A && git commit -m "ex15: yellow canary" && git push
```
```bash
argocd app get rollouts-demo --refresh
```
```bash
kubectl argo rollouts get rollout rollouts-demo -n rollouts --watch
```
Expect 1 yellow pod and 4 blue, the rollout **Paused** at step 1, about 20% yellow squares, and Argo CD showing the app as **Suspended**.

**4. Promote.**
```bash
kubectl argo rollouts promote rollouts-demo -n rollouts
```
It goes to 60%, waits 30 seconds, then 100%. The page turns yellow and Argo CD shows Healthy.

**5. Abort a bad release.** Change the image to `argoproj/rollouts-demo:red`:
```bash
git add -A && git commit -m "ex15: red canary" && git push
```
```bash
argocd app get rollouts-demo --refresh
```
When it pauses at 20% with red squares showing:
```bash
kubectl argo rollouts abort rollouts-demo -n rollouts
```
The page goes back to all yellow, and the Rollout is **Degraded**, because Git still asks for red. Fix Git:
```bash
git revert HEAD --no-edit && git push
```
```bash
argocd app get rollouts-demo --refresh
```
Back to Healthy.

**Check yourself, aloud:**
1. What is the difference between promote and abort, and why does an abort leave the app Degraded?
2. Why does Argo CD show Suspended during the pause?
3. Without a traffic router, why are the weights approximate, and what gives exact percentages?
4. How would a Prometheus query replace the human pause?

<details><summary>Answers</summary>

1. Promote moves on to the next steps; abort sends traffic back to the stable version. Abort doesn't change Git, so the desired state (red) and reality (yellow) disagree until you revert.
2. A paused rollout is neither progressing nor failing, and Argo CD maps that to Suspended.
3. Without a router, traffic follows pod counts. A service mesh or an ingress controller that supports weights (Istio, NGINX, ALB and others) splits traffic by exact percentage.
4. An AnalysisTemplate queries Prometheus (for example the success rate) during the steps and promotes or aborts automatically.
</details>

**Done when:** you promoted one canary, aborted another, and reverted Git back to a Healthy rollout.

---

## Part D. Break-fix drills

For each one, answer aloud first, then open the answer. D1 and D2 are worth doing hands-on.

<details><summary>D1. You pushed a change but nothing deploys. What do you check?</summary>

Refresh (polling is about 3 minutes; webhooks in production) → the app's `targetRevision` and `path` point where you pushed → repo access (`argocd repo list`) → the app's Conditions for render errors (`argocd app get <app>`) → repo-server logs (`kubectl -n argocd logs deploy/argocd-repo-server`).

Try it: `kubectl -n argocd patch application podinfo-helm --type merge -p '{"spec":{"source":{"targetRevision":"9.9.9"}}}'`, then `argocd app get podinfo-helm --refresh` and read the condition. Root's self-heal will undo your patch soon after.
</details>

<details><summary>D2. An app goes OutOfSync again after every sync. Why?</summary>

Something changes the object after it is applied: a defaulting webhook, an HPA, an operator, or a field Kubernetes rewrites. `argocd app diff <app>` shows the field; then use `ignoreDifferences` (with `RespectIgnoreDifferences`) or server-side diff.

Try it: `kubectl -n podinfo-dev scale deploy/podinfo --replicas=3`, then quickly `argocd app diff podinfo-dev`.
</details>

<details><summary>D3. Sync fails with "not permitted in project". What does it mean?</summary>

The AppProject doesn't allow that source repo, destination, or cluster-scoped kind (exercise 13). Fix the project through review, or fix the app. Never move the app to `default` to get around it.
</details>

<details><summary>D4. You deleted an Application and all its resources vanished. Why, and how do you avoid it?</summary>

The `resources-finalizer.argocd.argoproj.io` finalizer (and `argocd app delete`, which cascades by default) deletes managed resources. Use a non-cascading delete (`--cascade=false`) when moving ownership, and limit who may delete apps with project roles and RBAC.
</details>

<details><summary>D5. A canary is stuck. How do you investigate?</summary>

`kubectl argo rollouts get rollout <name> --watch`: which step, paused or degraded, the canary pods' status. Paused: promote or abort. A failed analysis: read the AnalysisRun. Then fix Git so the desired version is the one you want.
</details>

<details><summary>D6. Someone ran kubectl edit in production during an incident. What happens?</summary>

With self-heal, Argo CD reverts it within seconds. For a real emergency: turn off auto-sync on that one app (recorded), fix, commit the fix to Git, and turn auto-sync back on.
</details>

---

## Practise again

Your history is never rewritten. A reset is a normal commit that puts the lab files back to the starting state (the tag `lab-start`).

1. Optional: mark the run you finished.
```bash
git tag -a practice-run-2 -m "Second run of the GitOps exercises" && git push origin practice-run-2
```
2. Reset the files (it stops if you have uncommitted changes, and re-applies your repo URL):
```bash
./scripts/reset-lab.sh
```
```bash
git commit -m "reset: start practice run 3" && git push
```
3. Start on a fresh cluster:
```bash
kind delete cluster --name lab
```
```bash
kind create cluster --name lab
```
Then begin at exercise 1.

> [!NOTE]
> If you push the reset while an old cluster is still running, the root app prunes everything it created (its finalizer cascades). That is harmless, but a fresh cluster is cleaner.

---

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `metadata.annotations: Too long` when installing | Large CRDs. Use `kubectl apply --server-side --force-conflicts` (exercises 1 and 14). |
| UI unreachable, or CLI "connection refused" | The port-forward stopped. Start it again, then `argocd login` again. |
| `invalid session: account password has changed since token issued` | You changed the admin password. Run `argocd login localhost:8080 --username admin --insecure` again. |
| `error: you may only specify a single resource type` with `kubectl get ... -w` | `-w` watches one kind at a time. Watch pods instead. |
| Changed only the hook Job and nothing happened | Hooks are left out of the sync comparison. Change a normal resource too, or `argocd app sync <app>`. |
| Last Sync stuck at "Syncing", Job recreated in a loop | A failed hook being retried. Push the fix, or `argocd app terminate-op <app>`. |
| Pods `Pending` | Not enough memory for Docker. Give it 6 to 8 GB. |
| App stuck "Unknown" | Repo URL typo, or a private repo without credentials. Run `./scripts/set-repo-url.sh`. |
| ApplicationSet creates nothing | The path pattern matches no folders, or you didn't wait for its next Git check (about 3 minutes). `kubectl -n argocd describe applicationset podinfo`. |
| Two apps fight over the same objects (`SharedResourceWarning`) | One owner per resource. Delete the hand-made app (exercise 10). |
| After a reboot nothing responds | `docker start lab-control-plane`, wait for pods, restart the port-forward, log in again. |
| Rollouts demo pods fail with `exec format error` | The image has no build for your CPU. Use another demo image built for your platform. |

---

## Further reading

- [Argo CD Getting Started](https://argo-cd.readthedocs.io/en/stable/getting_started/)
- [Automated sync policy (prune, self-heal)](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/)
- [Sync phases, waves and hooks](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-waves/)
- [Diffing customisation (ignoreDifferences)](https://argo-cd.readthedocs.io/en/stable/user-guide/diffing/)
- [Projects](https://argo-cd.readthedocs.io/en/stable/user-guide/projects/)
- [ApplicationSet Git generator](https://argo-cd.readthedocs.io/en/stable/operator-manual/applicationset/Generators-Git/)
- [Argo Rollouts Getting Started](https://argo-rollouts.readthedocs.io/en/stable/getting-started/)
- [kind Quick Start](https://kind.sigs.k8s.io/docs/user/quick-start/)
- [podinfo](https://github.com/stefanprodan/podinfo)
