# gitops-lab

A hands-on GitOps lab on a local Kubernetes cluster: **Argo CD** and **Argo Rollouts** on [kind](https://kind.sigs.k8s.io/), driven entirely from this Git repo. Fifteen exercises take you from a first Application to app of apps, AppProjects, ApplicationSets, Helm sources and canary releases, each with a short explanation, the exact commands, what you should see and questions to check yourself.

**Start here: [docs/gitops-lab.md](docs/gitops-lab.md)** · Quick reference: [docs/cheatsheet.md](docs/cheatsheet.md)

| Part | What you practise |
|---|---|
| 0. Setup | Tools, your fork, a kind cluster |
| A. One application (1–9) | Install Argo CD, manual and auto sync, self-heal, prune, rollback, sync vs health, sync waves and hooks, `ignoreDifferences` |
| B. Many applications (10–13) | App of apps, AppProject guardrails, ApplicationSet per environment, Helm chart as a source |
| C. Progressive delivery (14–15) | Argo Rollouts canary: pause, promote, abort |
| D. Drills | Break-fix scenarios to explain aloud |

Observability (Prometheus, Grafana, Loki) has its own repo: [observability-lab](https://github.com/asmarun/observability-lab).

## Quick start

You need Docker, `git`, `kubectl`, `helm`, `kind`, the `argocd` CLI and the `kubectl argo rollouts` plugin (install steps in the guide).

1. Fork this repo (keep it public) and clone your fork.
2. Point the manifests at your fork, then commit and push:
   ```bash
   ./scripts/set-repo-url.sh
   ```
3. Create the cluster and follow the guide from exercise 1:
   ```bash
   kind create cluster --name lab
   ```

## Layout

```text
apps/
  podinfo/base/            Deployment, Service (+ ConfigMap, PreSync Job: commented out until their exercise)
  podinfo/overlays/dev     namespace podinfo-dev, 1 replica
  podinfo/overlays/prod    namespace podinfo-prod, 3 replicas
  rollouts-demo/           Rollout + Service (exercise 15)
argocd-apps/               watched by the root app; starts empty
bootstrap/root-app.yaml    the only manifest applied by hand (exercise 10)
later/argocd-apps/         Argo CD manifests you move into argocd-apps/ when you reach their exercise
docs/                      the lab guide and the cheatsheet
scripts/                   set-repo-url.sh (point manifests at your fork), reset-lab.sh (start a new practice run)
```

## Practise again

History is never rewritten. To start over, `./scripts/reset-lab.sh` stages a normal commit that puts the lab files back to the tag `lab-start`; commit it, push, and begin on a fresh cluster. Details in the guide's [Practise again](docs/gitops-lab.md#practise-again) section.

Completed runs are tagged `practice-run-N`. Each run's exercise commits (`exN: ...`) sit between its reset commit and its tag. The first run is tagged [`practice-run-1`](../../tree/practice-run-1).

## Credits

[podinfo](https://github.com/stefanprodan/podinfo) by Stefan Prodan, and [argoproj/rollouts-demo](https://github.com/argoproj/rollouts-demo) by the Argo project.
