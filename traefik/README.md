# Traefik 검증

[← 전체 검증 계획으로 돌아가기](../README.md)

## 목차
- [개요](#개요)
- [아키텍처 구성](#아키텍처-구성)
- [Phase 1. 기능 대응 매핑 결과](#phase-1-기능-대응-매핑-결과)
- [Phase 2. 아키텍처 비교](#phase-2-아키텍처-비교)
- [Phase 3. 테스트 시나리오 및 결과 요약](#phase-3-테스트-시나리오-및-결과-요약)
  - [3-1. 무중단](#3-1-무중단)
  - [3-2. 라우팅 규칙](#3-2-라우팅-규칙)
  - [3-3. 성능](#3-3-성능)
- [마이그레이션 소요/난이도](#마이그레이션-소요난이도)
- [참고문서](#참고문서)

## 개요
- **구현 방식**: Ingress / Gateway API 동시 지원 (IngressRoute CRD 포함)
- **버전**: TBD

## 아키텍처 구성
> RKE2 클러스터 내 배포 구성(HA 여부, LoadBalancer 연동 방식 등)을 정리한다.

## Phase 1. 기능 대응 매핑 결과

| ingress-nginx 기능 | 대응 가능 여부 | Traefik 매핑 방식 | 비고 |
|---|---|---|---|
| Path/Host routing | | IngressRoute / HTTPRoute | |
| Rewrite/Redirect | | Middleware | |
| TLS termination / cert-manager | | 인증서 외부 저장으로 정상지원 하며 let's Encrypt를 통한 자동갱신 기능을 내장하고 있음. |
| Rate limiting | | RateLimit Middleware | |
| IP whitelist | | IPWhiteList Middleware | |
| Session affinity | | Sticky session (Service 옵션) | |
| Custom headers | | Headers Middleware | |
| External auth | | ForwardAuth Middleware | |
| gRPC / WebSocket / HTTP2 | | 세가지 프로토콜 모두 지원 |https://doc.traefik.io/traefik/v3.0/user-guides/grpc/ |
| Body size / timeout | |기본적으로 body size의 limit 이 없음. traefik Buffering 미들웨어 crd 구성하여 bodysize 설정 필요 | https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/buffering/ |
| 자동 변환 도구 (ingress2gateway) | | | |

## Phase 2. 아키텍처 비교
- **Control/Data plane 구조 (단일 바이너리):**
  
    - 단일 바이너리 구조로 control-Plane, Data-Plane 나누어져 있지 않음.

- **리소스 사용량 (idle):**

  - 트래픽 인입 없을 경우 아래 처럼 Pod 당 CPU 1m, Memory 27Mi 사용으로 ingress Nginx 대비 Memory 사용률이 약 3/1 수준으로 더 가벼움.

    ```
    # traefik
    [root@control-plane ansible-code]# kubectl top pods -A | grep traefik 
    kube-system    rke2-traefik-5gcj7                                      1m           27Mi    

    # nginx
    [root@control-plane ansible-code]# kubectl top pods -A | grep nginx
    kube-system    rke2-ingress-nginx-controller-9tdd5                        1m           74Mi  
    ```

- **HA 구성:**
- **RKE2 연동 특이사항:** 

  - RKE2 1.35 부터 traefik 내장됨. 공식문서 상 [마이그레이션 가이드](https://docs.rke2.io/reference/ingress_migration) 제공
  
- Observability 통합(대시보드):

  - Nginx는 Nginx Proxy Manager가 필요하지만, Traefik은 Dashboard를 내장하고 있음.

    ![traeifk_dashboard](../images/traefik_dashboard.png)

- **확장 생태계 (Middleware):**
- **운영 복잡도:** 
- **커뮤니티/라이선스 (OSS vs Enterprise 경계):** 
  - OSS 제공, Rancher Prime 구독 시 SLA 제공.

## Phase 3. 테스트 시나리오 및 결과 요약
전체 수치는 [results/traefik/](../results/traefik/) 참고.

### 3-1. 무중단
- [ ] Pod kill 시 트래픽 영향
- [ ] Rolling upgrade 무중단 여부
- [ ] Config reload 시 connection draining
- [ ] Node drain 시 RTO
- [ ] Backend health check 반응 속도

### 3-2. 라우팅 규칙
- [ ] Path/Host 라우팅
- [ ] Header/Query 기반 라우팅
- [ ] Weighted routing (canary/blue-green)
- [ ] Redirect/Rewrite
- [ ] mTLS/SNI

### 3-3. 성능
- [ ] RPS / Connections per second / Throughput(MB/s)
- [Latency (p50/p95/p99)](../results/traefik/Latency_(p50,p90,p99)/)
- [ ] TLS Handshake per second (Full handshake vs Session resumption)
- [ ] Payload 크기별 성능 (Small/Medium/Large), Chunked transfer encoding
- [ ] Config Scale: Route 개수(10/100/1,000/10,000)별 성능 저하
- [ ] Config Propagation Latency (라우팅 변경 반영 시간)
- [ ] Backend Endpoint 개수 증가에 따른 성능/메모리 영향
- [ ] 프로토콜별 성능 (HTTP/1.1 vs HTTP/2 vs HTTP/3, gRPC, WebSocket)
- [ ] Soak test (장시간 지속 부하)
- [ ] Spike test / Breaking point 탐색
- [ ] 부하 시 CPU/Memory 사용량 (정규화 지표: CPU per 1K RPS, Memory per 1K Route)
- [ ] 동시 커넥션 처리 능력

## 마이그레이션 소요/난이도
traefik은 ingress-nginx에서 사용되는 대부분의 annotation 마이그레이션을 지원함.

또한 RKE2 측면에서 실제 Migration provider를 제공해 주기 때문에, SUSE 사용 중이라면 마이그레이션 정책을 수립하는데 있어 수월함.



## 참고문서
- [Nginx vs Traefik p50, p90, p99 측정문서](https://hhf.technology/blog/traefik-vs-nginx)
- [Ingress NGINX to Traefik Migration Guide](https://docs.rke2.io/reference/ingress_migration)
- [ingress-nginx annotation 의 traefik 지원 범위 문서](https://doc.traefik.io/traefik/reference/routing-configuration/kubernetes/ingress-nginx/)
- [Nginx 내부 로직 관련 블로그 글](https://velog.io/@msung99/Nginx-1995%EB%85%84-%EC%97%AD%EC%82%AC%EB%B6%80%ED%84%B0-%EB%9C%AF%EC%96%B4%EB%B3%B4%EB%8A%94-Nginx-%EB%93%B1%EC%9E%A5%EB%B0%B0%EA%B2%BD%EB%B6%80%ED%84%B0-%EB%82%B4%EB%B6%80-%EB%A9%94%EC%BB%A4%EB%8B%88%EC%A6%98%EA%B9%8C%EC%A7%80)