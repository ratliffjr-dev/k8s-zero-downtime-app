# Usage:  make <target> DOCKERHUB_USER=<your-docker-hub-username>
DOCKERHUB_USER ?= $(error Set DOCKERHUB_USER, e.g. make push DOCKERHUB_USER=yourname)
TAG            ?= v1.0.0
BACKEND        = $(DOCKERHUB_USER)/k8s-app-backend:$(TAG)
FRONTEND       = $(DOCKERHUB_USER)/k8s-app-frontend:$(TAG)

.PHONY: lint test up down build push set-image cluster secret deploy status zero-downtime clean

lint:            ## lint Python (same check as CI)
	ruff check .

test:            ## unit tests with coverage (CI fails under 90%)
	cd backend && python -m pytest -q --cov=app --cov-report=term-missing --cov-fail-under=90

up:              ## run locally with Docker Compose -> http://localhost:8080
	docker compose up --build -d && docker compose ps

down:
	docker compose down

build:           ## build both images with version tags
	docker build -t $(BACKEND) ./backend
	docker build -t $(FRONTEND) ./frontend

push: build      ## push both images to Docker Hub
	docker push $(BACKEND)
	docker push $(FRONTEND)

set-image:       ## point the k8s manifests at your Docker Hub images
	sed -i "s#newName: .*/k8s-app-backend#newName: $(DOCKERHUB_USER)/k8s-app-backend#; s#newName: .*/k8s-app-frontend#newName: $(DOCKERHUB_USER)/k8s-app-frontend#; s#newTag: .*#newTag: $(TAG)#" k8s/kustomization.yaml

cluster:         ## create a local 3-node kind cluster
	kind create cluster --config kind/cluster.yaml

secret:          ## create k8s/secret.env from the example (edit the value after)
	@test -f k8s/secret.env || cp k8s/secret.env.example k8s/secret.env
	@echo "Edit k8s/secret.env and set API_KEY"

deploy:          ## apply everything and wait for rollouts
	kubectl apply -k k8s/
	kubectl -n k8s-app rollout status deployment/backend --timeout=120s
	kubectl -n k8s-app rollout status deployment/frontend --timeout=120s

status:
	kubectl -n k8s-app get pods,svc -o wide

zero-downtime:   ## restart every pod under load and count failed requests
	./scripts/zero-downtime-test.sh

clean:           ## delete the kind cluster
	kind delete cluster --name k8s-app
