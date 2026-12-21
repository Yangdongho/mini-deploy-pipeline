# Mini Deploy Pipeline

> 현재 구현은 **Kubernetes(kind) 기반 Blue/Green 자동 배포**입니다. 아래의 Docker Compose 내용은 프로젝트의 이전 단계 기록입니다.

## 현재 구현: Kubernetes Blue/Green CD

`test-bluegreen` 브랜치에서 `backend/`, `k8s/` 또는 Kubernetes Workflow를 변경해 push하면, Ubuntu VM의 GitHub Actions self-hosted runner가 같은 VM의 `kind-study` 클러스터에 배포합니다. README만 수정한 push는 배포를 실행하지 않습니다.

```text
Git push → GitHub Actions → self-hosted runner → Docker image build
         → kind 노드에 이미지 로드 → 대기 Blue/Green Deployment rollout
         → 대상 Pod 응답 확인 → Service selector 전환
         → Kustomize Patch를 Git에 기록
```

### 구성

| 항목 | 현재 구현 |
|---|---|
| 클러스터 | Ubuntu VM의 kind `study` 클러스터 (`kind-study` context) |
| 앱 | Flask backend, Blue/Green Deployment 각 1 replica |
| 트래픽 전환 | `backend-service`의 `slot` selector 변경 |
| 선언 파일 | `k8s/base/`와 `k8s/overlays/live/`의 Kustomize |
| 자동화 | `.github/workflows/k8s-deploy.yml`, `k8s/deploy.sh`, `k8s/switch.sh` |
| 이미지 | `mini-backend:<commit-prefix>-<run-number>-<attempt>`, 로컬 빌드 후 `kind load` |

### 배포와 검증

1. 배포 전 Kustomize diff로 Git 선언과 클러스터의 기존 상태를 비교합니다.
2. 현재 Service 슬롯의 반대편에 새 이미지를 배포하고 rollout을 확인합니다.
3. 대상 Pod의 응답이 `Hello from Blue` 또는 `Hello from Green`인지 확인한 후 Service를 전환합니다.
4. 전환 후 Service 응답과 Kustomize diff를 확인합니다.
5. Workflow가 변경된 이미지·Service Patch를 `test-bluegreen` 브랜치에 자동 커밋합니다. 이 커밋은 새 Workflow 실행을 다시 만들지 않습니다.

VM에서 현재 상태를 확인할 때는 저장소 루트에서 다음을 실행합니다.

```bash
kubectl get svc backend-service -o jsonpath='{.spec.selector.slot}{"\n"}'
kubectl diff -k k8s/overlays/live
```

배포 실패가 항상 전체 롤백을 뜻하지는 않습니다. 대상 이미지 rollout 후 응답 검사에 실패하면 Service는 기존 슬롯을 유지하지만, 대기 슬롯은 새 이미지로 남을 수 있습니다. `switch.sh`는 전환 후 Service 검증이 실패하면 이전 selector로 복구합니다. 실패 원인 조사 후 수정본을 대기 슬롯에 재배포하거나, 필요하면 Deployment와 이미지 Patch를 함께 이전 버전으로 맞춥니다.

**검증 기록:** 2026-12-21 GitHub Actions의 Kubernetes Deploy 단계와 Record live patches 단계이 성공했고, Service는 Green, `kubectl diff -k k8s/overlays/live`는 출력 없이 종료됐습니다.

---

## 이전 단계: Docker Compose Blue/Green

Docker Compose 기반 Blue-Green 배포와 GitHub Actions Self-hosted Runner를 활용한 컨테이너 배포 자동화 프로젝트입니다.

Flask Backend와 Nginx Reverse Proxy를 Blue-Green 구조로 구성하고, Local Private Registry와 GitHub Actions를 연동하여 다음 흐름을 자동화했습니다.

```text
git push
→ GitHub Actions
→ self-hosted runner
→ Docker image build
→ Local Registry push
→ inactive backend deploy
→ health check
→ nginx upstream switch
```

---

# Architecture

```mermaid
flowchart TD
    A[Developer git push] --> B[GitHub Repository]
    B --> C[GitHub Actions]
    C --> D[Self-hosted Runner]
    D --> E[deploy.sh]

    E --> F[Docker Build]
    F --> G[Local Registry]
    G --> H[Docker Compose]

    H --> I[Backend Blue]
    H --> J[Backend Green]

    K[Nginx Reverse Proxy] --> I
    K --> J
    L[Client] --> K

    M[cAdvisor] --> N[Prometheus]
    N --> O[Grafana]
```

---

# Features

- Docker Compose 기반 Blue-Green 배포
- Nginx Reverse Proxy 기반 트래픽 전환
- Health Check 성공 시에만 active backend 변경
- Local Private Registry 기반 이미지 버전 관리
- GitHub Actions Self-hosted Runner 기반 자동 배포
- Prometheus / cAdvisor / Grafana 기반 컨테이너 모니터링
- Active backend 장애 상황 재현 및 복구 테스트

---

# Tech Stack

| Component | Description |
|---|---|
| OS | Rocky Linux |
| Backend | Flask |
| Proxy | Nginx |
| Container | Docker, Docker Compose |
| Registry | Local Private Registry |
| CI/CD | GitHub Actions, Self-hosted Runner |
| Monitoring | Prometheus, cAdvisor, Grafana |
| Script | Bash |

---

# Project Structure

```text
mini-deploy-pipeline
│
├── backend
│   ├── app.py
│   └── dockerfile
│
├── nginx
│   ├── dockerfile
│   ├── default.conf
│   ├── upstream.blue
│   ├── upstream.green
│   └── upstream.conf
│
├── monitoring
│   ├── docker-compose.yml
│   └── prometheus.yml
│
├── docs
│   └── monitoring-test.md
│
├── .github/workflows
│   └── workflow.yml
│
├── docker-compose.yml
├── deploy.sh
├── health_check.sh
├── switch.sh
├── rollback.sh
└── README.md
```

---

# Deployment Flow

배포는 `deploy.sh`를 통해 진행됩니다.

```text
1. 현재 active backend 확인
2. 반대편 inactive backend를 target으로 지정
3. Backend Docker image build
4. Local Registry에 image push
5. target backend 컨테이너 재생성
6. Health Check 수행
7. Nginx upstream 전환
8. 기존 active backend stop
```

예시:

```text
active = blue
target = green

green backend 배포
→ health check 성공
→ nginx upstream green 전환
→ blue backend stop
```

---

# GitHub Actions (Docker Compose 이전 단계)

초기에는 `test-bluegreen` 브랜치 push로 Docker Compose 배포를 실행했습니다. 현재 Docker Workflow는 수동 실행 전용입니다.

```text
Developer push
→ GitHub Actions
→ Self-hosted Runner
→ deploy.sh
→ Blue-Green Deploy
```

GitHub Actions 환경에서는 `GITHUB_SHA`를 이미지 태그로 사용하여 배포된 컨테이너가 어떤 커밋 기준인지 추적할 수 있습니다.

```text
localhost:5000/mini-backend:<commit-hash>
```

---

# Monitoring

Prometheus, cAdvisor, Grafana를 사용하여 컨테이너 상태를 모니터링했습니다.

```text
cAdvisor
→ Docker container metrics 수집

Prometheus
→ metrics 저장

Grafana
→ CPU / Memory / Network 시각화
```

확인한 주요 메트릭:

```text
container_cpu_usage_seconds_total
container_memory_usage_bytes
container_network_receive_bytes_total
```

---

# Failure Test

Active backend 컨테이너를 중지하여 장애 상황을 재현했습니다.

```text
active backend stop
→ nginx upstream 대상 없음
→ 502 Bad Gateway 발생
→ switch.sh로 반대편 backend 전환
→ 서비스 복구 확인
```

자세한 테스트 기록은 `docs/monitoring-test.md`에 정리했습니다.

---

# Troubleshooting

## docker compose up 실행 시 pull access denied

원인:

```text
BACKEND_IMAGE 환경변수 없이 docker compose up 실행
→ 기본값 mini-backend:latest 사용
→ 로컬 이미지 없음
→ Docker Hub pull 시도
→ 실패
```

해결:

```bash
BACKEND_IMAGE=localhost:5000/mini-backend:<tag> docker compose -p deploy-test up -d
```

## docker run으로 nginx 실행 시 backend-blue를 찾지 못함

원인:

```text
backend-blue는 Docker Compose network 내부의 service DNS 이름입니다.
docker run으로 단독 실행하면 Compose network와 service DNS를 사용할 수 없습니다.
```

정리:

```text
단일 컨테이너 테스트
→ docker run 가능

여러 컨테이너가 서비스명으로 통신하는 구조
→ docker compose 사용
```

---

# Improvement History

초기에는 Bash 기반 단일 컨테이너 배포 구조로 시작했습니다.

이후 다음 순서로 개선했습니다.

```text
Bash Deploy Script
→ Docker Build / Run
→ Docker Compose 2-Tier
→ Nginx Reverse Proxy
→ Blue-Green Deploy
→ Monitoring
→ Local Private Registry
→ GitHub Actions Self-hosted Runner 자동 배포
```

---

# Future Improvements

- Ansible 기반 서버 설정 자동화
- Build 서버와 운영 서버 분리
- 외부 Private Registry 연동
- 승인 기반 CD Job 구성
- Blue-Green 실패 시 자동 Rollback 추가
- Alertmanager 기반 알림 연동

---

# Docker Compose 단계 요약

이 프로젝트는 단순 Bash 배포 스크립트에서 시작하여 Docker Compose 기반 Blue-Green 배포 구조로 확장한 프로젝트입니다.

Local Registry와 GitHub Actions Self-hosted Runner를 연동하여 이미지 빌드, 저장, 배포, Health Check, 트래픽 전환까지 자동화했습니다.

또한 Prometheus, cAdvisor, Grafana를 통해 컨테이너 상태를 모니터링하고, backend 장애 상황에서 Nginx upstream 전환을 통한 복구 흐름을 검증했습니다.
