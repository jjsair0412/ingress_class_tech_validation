# Ingress Class 검증

## 목차
- [목표](#목표)
  - [대상](#대상)
  - [환경](#환경)
  - [폴더 구조](#폴더-구조)
- [Phase 1. 기능 대응 가능 여부 (Feature Parity)](#phase-1-기능-대응-가능-여부-feature-parity)
- [Phase 2. 아키텍처 레벨 비교](#phase-2-아키텍처-레벨-비교)
- [Phase 3. 실제 테스트](#phase-3-실제-테스트)
  - [3-1. 무중단 (Zero-downtime / Resilience)](#3-1-무중단-zero-downtime--resilience)
  - [3-2. 라우팅 규칙](#3-2-라우팅-규칙)
  - [3-3. 성능](#3-3-성능)
  - [3-4. 마이그레이션 실습](#3-4-마이그레이션-실습)

## 목표
Ingress-Nginx EoS에 따른 대체제 기술 검증

검증은 아래 3단계 순서로 진행한다. 1단계에서 필수 기능 대응이 안 되는 후보는 2, 3단계 진행 의미가 없으므로 우선순위를 따른다.

1. **기능 대응 가능 여부** — ingress-nginx에서 쓰던 기능/annotation을 대체 가능한지
2. **아키텍처 레벨 비교** — 구조, 리소스 사용량, 운영 복잡도 등 정성적 비교
3. **실제 테스트** — 무중단, 라우팅 규칙, 성능 등 정량적 검증

### 대상

| # | 대상 | 구현 방식 | 상세 문서 |
|---|---|---|---|
| 1 | Envoy Gateway | Kubernetes Gateway API | [envoy-gateway/README.md](./envoy-gateway/README.md) |
| 2 | Kong Gateway | Ingress + Gateway API | [kong/README.md](./kong/README.md) |
| 3 | Istio | Gateway API (Istio Ingress Gateway) | [istio-gateway-api/README.md](./istio-gateway-api/README.md) |
| 4 | Traefik | Ingress + Gateway API | [traefik/README.md](./traefik/README.md) |

> "Kubernetes Gateway API"는 스펙(spec)이며 별도 컨트롤러 구현체가 필요하다. 본 검증에서는 구현체로 **Envoy Gateway**를 사용한다.

### 환경
- RKE2 Kubernetes Cluster
  - CNI : Cilium 
          (*대규모 환경을 산정하고 검증하기에, kube-proxy 대체로 eBPF Mode)

### 폴더 구조
```
.
├── README.md                  # 전체 검증 계획 (본 문서)
├── code                       # 테스트 시 사용한 Ansible 등의 IaC 코드
    └── ansible/
├── envoy-gateway/README.md    # Envoy Gateway 검증 내역
├── kong/README.md             # Kong Gateway 검증 내역
├── istio-gateway-api/README.md# Istio Gateway API 검증 내역
├── traefik/README.md          # Traefik 검증 내역
└── results/                   # 대상별 측정 결과(성능/부하테스트 등) 관리
    ├── envoy-gateway/
    ├── kong/
    ├── istio-gateway-api/
    └── traefik/
```

각 후보 폴더의 README.md는 아래 공통 목차를 따른다.

1. 개요 / 아키텍처 구성
2. Phase 1 — 기능 대응 매핑 결과
3. Phase 2 — 아키텍처 비교
4. Phase 3 — 테스트 시나리오 및 결과 요약 (상세 수치는 `results/`로 링크)
5. 마이그레이션 소요/난이도
6. 참고문서

---

## Phase 1. 기능 대응 가능 여부 (Feature Parity)

ingress-nginx에서 실사용 중인 annotation/기능 기준 대체 가능 여부 매핑.

- [ ] Path-based / Host-based routing, wildcard host
- [ ] Rewrite target (`rewrite-target`), redirect
- [ ] TLS termination, SNI, cert-manager 연동 (`cert-manager.io/cluster-issuer`)
- [ ] Rate limiting, IP whitelist (`whitelist-source-range`)
- [ ] Session affinity (sticky session, cookie 기반)
- [ ] Custom headers 삽입/제거
- [ ] External auth 연동 (`auth-url` / `auth-snippet`, forward-auth)
- [ ] gRPC, WebSocket, HTTP/2 지원
- [ ] Body size 제한, timeout, buffer 설정
- [ ] 기존 Ingress 리소스 → 신규 CRD 자동 변환 도구 존재 여부 (예: `ingress2gateway`)

## Phase 2. 아키텍처 레벨 비교

- Control plane / Data plane 구조
- 리소스 사용량 (idle 상태 CPU/Memory footprint)
- HA 구성 방식 (replica 다중화, leader election, 무상태 여부)
- RKE2 특이사항 (CNI 호환성, LoadBalancer 연동 방식)
- Observability 통합 (Prometheus ServiceMonitor, OpenTelemetry 지원 여부)
- 확장 생태계 (Plugin/Middleware/Traffic Management/PatchPolicy 등 커스터마이징 방법론)
- 운영 복잡도/러닝커브 (CRD 개수, 설정 방식, GitOps 적합성)
- 커뮤니티/라이선스 (OSS vs Enterprise 기능 경계, 프로젝트 성숙도)

## Phase 3. 실제 테스트

### 3-1. 무중단 (Zero-downtime / Resilience)
- Controller Pod 1개 강제 kill 시 트래픽 영향(에러율, 순단 시간) 측정
- Rolling upgrade(버전 업그레이드) 중 무중단 여부
- 라우팅 규칙 변경(config reload) 시 in-flight 커넥션 유지 여부 (connection draining)
- Node drain 시 재스케줄링 및 트래픽 복구 시간(RTO)
- Backend Pod down 시 health check 기반 자동 제외(active/passive) 속도

### 3-2. 라우팅 규칙
- Path/Host 기반 라우팅 정확도 (exact/prefix/regex)
- Header/Query 기반 라우팅 (canary, A/B)
- Weighted routing / traffic splitting (canary, blue-green 배포)
- Redirect/Rewrite 동작 검증
- mTLS, SNI 기반 라우팅

### 3-3. 성능
- **처리량**: RPS, Connections per second(신규 연결 생성 속도), Throughput(MB/s)
- **Latency**: p50/p95/p99 (부하 테스트 도구: k6, vegeta 등)
- **TLS 처리 성능**: TLS Handshake per second, Full handshake vs Session resumption 비율별 성능
- **Payload 크기별 성능**: Small(1KB)/Medium(100KB)/Large(10MB+)별 처리량·latency, Chunked transfer encoding
- **Config Scale (설정 규모 확장성)**: Route/Rule 개수(10/100/1,000/10,000)별 성능 저하, Backend Endpoint 개수 증가 영향, Config Propagation Latency(라우팅 변경이 실제 반영되기까지 걸리는 시간)
- **프로토콜별 성능**: HTTP/1.1 vs HTTP/2 vs HTTP/3(QUIC), gRPC streaming 처리량, WebSocket 동시 연결·메시지 처리량
- **부하 패턴**: Soak test(장시간 지속 부하, 예: 24h), Spike test(급격한 부하 증가), Breaking point 탐색(부하 점증 시 에러율 급등 임계점)
- **리소스 사용량**: 부하 시 CPU/Memory 사용량, 정규화 지표(CPU per 1K RPS, Memory per 1K Route)
- **동시 커넥션 처리 능력**

### 3-4. 마이그레이션 실습
- 실제 사용 중인 ingress-nginx 리소스 1~2개를 각 대상으로 변환/이관해보고 소요 시간·난이도 기록

측정 수치/그래프 등 결과 데이터는 각 후보의 `results/<후보명>/` 폴더에서 관리한다.

### 참고문서
