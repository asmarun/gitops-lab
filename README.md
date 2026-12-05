# gitops-lab

Hands-on lab for GitOps (Argo CD, Argo Rollouts) and observability (Prometheus, Grafana, Loki) on a local kind cluster.

Lab guides (in my notes vault):
- `Learn/DevOps/GitOps/9. GitOps Hands-on Lab - ArgoCD and Rollouts on kind.md`
- `Learn/DevOps/Observability/9. Observability Hands-on Lab - Prometheus, Grafana and Loki on kind.md`

Keep this repo **public**: Argo CD can then read it without credentials, and nothing in it is secret.

## Layout
```text
apps/
  podinfo/base/            Deployment, Service (+ ConfigMap, PreSync Job, ServiceMonitor: commented out in kustomization.yaml)
  podinfo/overlays/dev     namespace podinfo-dev, 1 replica, message "dev"
  podinfo/overlays/prod    namespace podinfo-prod, 3 replicas, message "prod"
  rollouts-demo/           Rollout + Service (GitOps exercise 15)
  podinfo-canary/          Rollout + AnalysisTemplate on Prometheus (observability exercise 17)
argocd-apps/               watched by the root app: AppProject, ApplicationSet, Helm app
bootstrap/root-app.yaml    the only manifest applied by hand (GitOps exercise 10)
later/argocd-apps/         Applications to move into argocd-apps/ when you reach their exercise
observability/             Helm values and manifests for the observability lab (applied with helm/kubectl)
```

## Exercise map
| Exercise | What to change in this repo |
|---|---|
| GitOps 2 | Nothing: `argocd app create podinfo-dev ... --path apps/podinfo/overlays/dev` |
| GitOps 3 | Edit the message in `apps/podinfo/overlays/dev/kustomization.yaml` |
| GitOps 5 | Uncomment `configmap.yaml` in `apps/podinfo/base/kustomization.yaml`, push; then comment it again |
| GitOps 7 | Set the image tag in `apps/podinfo/base/deployment.yaml` to `does-not-exist`; revert after |
| GitOps 8 | Uncomment `configmap.yaml` and `migrate-job.yaml`; later change the Job command to `exit 1` |
| GitOps 10 | `git mv argocd-apps/{project-lab,appset-podinfo,podinfo-helm}.yaml later/argocd-apps/`, add `argocd-apps/.gitkeep`; then `argocd app delete podinfo-dev --yes` and `kubectl apply -n argocd -f bootstrap/root-app.yaml` |
| GitOps 11 | `git mv later/argocd-apps/project-lab.yaml argocd-apps/` (add a `sync-wave: "-1"` annotation first) |
| GitOps 12 | `git mv later/argocd-apps/appset-podinfo.yaml argocd-apps/` |
| GitOps 13 | Add a bad Application targeting `kube-system`, remove it; then `git mv later/argocd-apps/podinfo-helm.yaml argocd-apps/` |
| GitOps 12 (try) | Copy `overlays/dev` to `overlays/staging`, rename to staging |
| GitOps 15 | After installing the Rollouts controller: `git mv later/argocd-apps/rollouts-demo.yaml argocd-apps/`; then change the image colour |
| Observability 3 | Uncomment `servicemonitor.yaml` in the base kustomization |
| Observability 6–8 | `kubectl apply -f observability/rules-podinfo.yaml` (all three rule groups) |
| Observability 9 | `helm upgrade ... -f observability/kps-values.yaml -f observability/kps-values-alertmanager.yaml` |
| Observability 17 | `git mv later/argocd-apps/podinfo-canary.yaml argocd-apps/`; `kubectl apply -f observability/loadgen-canary.yaml`; bad release = swap the `command` in `apps/podinfo-canary/rollout.yaml` |

## First push
Create an empty public repo `gitops-lab` under `asmarun` on GitHub (no README), then:
```bash
cd ~/arun_files/gitops-lab
git init -b main
git add .
git commit -m "Lab scaffold: podinfo, Argo CD apps, Rollouts, observability"
git remote add origin https://github.com/asmarun/gitops-lab.git
git push -u origin main
```

## Check locally before pushing
```bash
kubectl kustomize apps/podinfo/overlays/dev
kubectl kustomize apps/podinfo/overlays/prod
```
