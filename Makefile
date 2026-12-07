# akisok-agent on homelab-k8s. Argo CD deploys it from homelab-gitops apps/akisok;
# see docs/deploy.md. These targets only manage the Secrets that stay out of git, and look.
export KUBECONFIG ?= $(HOME)/homelab-k8s/kubeconfig
NS := akisok
REGISTRY := nexus-lan.keresifon.com
ENV_FILE ?= .env
GIT_SSH_KEY_FILE ?= $(HOME)/.config/akisok/id_ed25519
KEYCHAIN_SERVICE ?= nexus-k8s-pull

.PHONY: secrets git-ssh pull-secret status logs restart uninstall-mac-cron

secrets:  ## sync .env into akisok-agent-env, then restart the admin UI (the CronJob reads it each run)
	@kubectl -n $(NS) create secret generic akisok-agent-env \
	  --from-env-file=$(ENV_FILE) --dry-run=client -o yaml | kubectl apply -f -
	@kubectl -n $(NS) rollout restart deploy/akisok-admin
	@kubectl -n $(NS) rollout status deploy/akisok-admin --timeout=5m

git-ssh:  ## replace akisok-git-ssh from the key file on this Mac
	@kubectl -n $(NS) create secret generic akisok-git-ssh \
	  --from-file=id_ed25519="$(GIT_SSH_KEY_FILE)" --dry-run=client -o yaml | kubectl apply -f -

pull-secret:  ## recreate nexus-pull (only after the namespace was rebuilt; shared with akisok-site)
	@kubectl -n $(NS) create secret docker-registry nexus-pull \
	  --docker-server=$(REGISTRY) --docker-username=k8s-pull \
	  --docker-password="$$(security find-generic-password -s $(KEYCHAIN_SERVICE) -w)" \
	  --dry-run=client -o yaml | kubectl apply -f -

status:
	@kubectl -n $(NS) get deploy,pods,svc,cronjob,jobs -o wide

logs:
	@kubectl -n $(NS) logs -f deploy/akisok-admin

restart:
	@kubectl -n $(NS) rollout restart deploy/akisok-admin

uninstall-mac-cron:
	@scripts/uninstall_pipeline_schedule.sh
