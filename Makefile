SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

.PHONY: help init plan apply validate test dashboards bootstrap smoke cost pause resume destroy

help: ## Lista os alvos disponíveis
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-12s %s\n", $$1, $$2}'

init: ## terraform init em infra/
	cd infra && terraform init

plan: ## terraform plan salvo em infra/tfplan
	cd infra && terraform plan -out=tfplan

apply: ## Aplica o plano salvo em infra/tfplan
	cd infra && terraform apply tfplan

validate: ## Checagens locais de Terraform (fmt + validate + tflint)
	cd infra && terraform fmt -check -recursive -diff
	cd infra && terraform validate -no-color
	cd infra && tflint --format compact

test: ## Testes e vet do app Go
	cd app && test -z "$$(gofmt -l .)" && go vet ./... && go test ./...

dashboards: ## Regenera os dashboards JSON do Grafana
	python3 scripts/gen-dashboards.py

bootstrap: ## Instala Argo CD, secrets e app-of-apps no cluster
	./scripts/bootstrap.sh

smoke: ## Smoke test HTTP + Kubernetes
	./scripts/smoke-test.sh

cost: ## Crédito restante, runway, custo do mês e estado da VM
	./scripts/cost-status.sh

pause: ## Desaloca a VM (para o compute billing)
	./scripts/pause.sh

resume: ## Liga a VM novamente e aguarda a API responder
	./scripts/resume.sh

destroy: ## Destrói todos os recursos Azure (pede confirmação)
	./scripts/destroy.sh
