![Traefik v3 vs Nginx Latency Comparison](../assets/latency-comparison.svg)

| 솔루션 명 | p50 | p90 | p99 |
|---|---|---|---|
| Traefik | 12.56 ms | 22.93 ms | 35.96 ms |
| Nginx | 9.18 ms | 17.02 ms | 28.29 ms |

**Nginx 대비 Latency Percentile 비교 (p50/p90/p99)**

p50에서는 37% 차이지만 p99에서는 27%로 줄어드는 모습. 

이는 nginx가 절대적인 처리 속도는 더 빠르지만, 극단적인 상황(꼬리 지연)에서는 두 프록시 모두 비슷한 비율로 열화 된다는 의미임. 

즉 Traefik의 약점은 p99로 갈수록 최악으로 나빠진다 보단, Nginx 대비 전체적으로 느림 이 맞음.

traefik은 Go, Goroutine 기반이기 때문에 BackEnd 자동 discovery 등의 동적 처리에 유리한 구조를 가지고 있으나 자체 GC가 있으며, Nginx는 GC자체가 없는 C 기반 프로세스기 때문에 구조적 한계라 볼 수 있음.

그러나 p50 ~ p99에 따라 증가율이 Nginx가 Treafik보다 더 높음.
- Traefik: 12.56ms → 35.96ms (약 2.86배)
- Nginx: 9.18ms → 28.29ms (약 3.08배)   

이는 지연 분포의 일관성 측면에선 Traefik이 Nginx보다 일관적인 환경을 제공할 수 있다는것으로도 해석이 가능함.

조금더 상세히 Nginx 내부구조를 보고 Treafik을 비교해보면, 다음과 같음.

| 요소 | nginx (C) | Traefik (Go) |
|---|---|---|
| 동시성 단위 | Worker Process (OS 프로세스, 코어 수만큼) | Goroutine (Go 런타임이 관리하는 경량 스레드, 수만 개까지 생성 가능) |
| 스케줄링 | 큐 안에 인입된 요청을 넣어두며, Worker Process가 코어 수만큼 생성됨. 느린요청은 스레드 풀에서 관리 → context switching 최소 | Go 런타임 스케줄러(M:N 모델)가 goroutine을 OS 스레드에 동적으로 매핑 → 스케줄링 오버헤드 존재 |
| 메모리 관리 | GC 없음, 수동 메모리 관리로 초저수준 최적화 | Go GC(가비지 컬렉터) 동작 → GC pause/stop-the-world로 인한 지연 발생 가능 |
| 이벤트 처리 | 순수 C로 작성된 event loop, OS epoll을 거의 직접 다룸 | Go 런타임의 netpoller 위에 HTTP 서버 추상화 계층이 여러 겹 존재 |


- p50에서 격차가 가장 컸던 것(37%)은 평상시 이벤트 루프 순수 처리 속도 차이 — nginx의 최적화된 C 이벤트 루프 vs Go 런타임 오버헤드가 그대로 드러나는 구간
- p99로 갈수록 격차가 줄어든 것(27%)은 — 극단적 부하 상황에서는 두 아키텍처 모두 OS 레벨 병목(네트워크, 커널 큐잉)에 수렴하기 때문일 가능성이 큼. 즉 "어떤 프록시를 쓰든 결국 OS가 감당 못하면 둘 다 느려진다"는 공통 한계 구간에 가까워지는 것