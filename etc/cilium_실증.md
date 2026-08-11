# Cilium kube-proxy replacement 환경에서 ClusterIP 트래픽 경로 실증

## 0. 배경

- RKE2 클러스터에서 kube-proxy를 제거하고 Cilium eBPF kube-proxy replacement로 대체
- 노드(`control-plane`)에서 ClusterIP로 `traceroute`를 찍었을 때 default gateway(ISP 라우터)로 빠지는 현상 발견 → "eBPF가 정상 동작하는 게 맞나?"라는 의문에서 출발한 검증 과정

### 환경 정보

```
[root@control-plane ansible-code]# ip route
default via 220.1.12.254 dev enp1s0 proto static metric 100
10.42.0.0/24 via 10.42.0.247 dev cilium_host proto kernel src 10.42.0.247
10.42.0.247 dev cilium_host proto kernel scope link
10.42.1.0/24 via 10.42.0.247 dev cilium_host proto kernel src 10.42.0.247 mtu 1450
220.1.12.0/24 dev enp1s0 proto kernel scope link src 220.1.12.15 metric 100
```

- 노드 물리 NIC: `enp1s0` (220.1.12.15)
- `cilium_host`: 호스트 root netns가 파드/서비스 네트워크로 나갈 때 쓰는 앵커 인터페이스, 자체 IP `10.42.0.247`
- 대상 서비스: `my-nginx` (ClusterIP `10.43.182.79`, NodePort `30133`, 백엔드 파드 `10.42.1.192:80`)

---

## 1. 증상: traceroute가 default gateway로 새는 이유

```
traceroute to my-nginx.default.svc.cluster.local (10.43.182.79), 30 hops max
 1  10.42.0.247 (cilium_host)
 2  softbank220001012254.bbtec.net (220.1.12.254)  ← ISP 게이트웨이
 3~30  * * *  (응답 없음, 이후 전부 타임아웃)
```

### 원인

1. ClusterIP(`10.43.182.79`)는 **커널 라우팅 테이블에 존재하지 않는 가상 IP**다. 실제 네트워크 경로가 아니라 Cilium eBPF의 서비스 맵(protocol + port 기준)에만 정의되어 있다.
2. `my-nginx` 서비스는 `TCP/80`으로만 정의되어 있는데, `traceroute` 기본 동작은 **UDP 높은 포트(33434+)** 또는 **ICMP**를 사용한다. 이는 서비스 정의와 매칭되지 않으므로 eBPF DNAT 훅을 타지 않는다.
3. eBPF에서 처리되지 않은 패킷은 그대로 커널 라우팅 테이블로 넘어가는데, `10.43.0.0/16`(서비스 CIDR) 라우트가 테이블에 없으므로 `default via 220.1.12.254`로 폴백되어 인터넷으로 새나간다.
4. `10.43.182.79`는 실제 존재하지 않는 사설 대역이라 ISP 구간 이후로는 응답이 올 수 없어 전부 타임아웃.

**결론: 버그가 아니라 정상 동작.** ClusterIP는 프로토콜/포트가 일치하는 트래픽만 eBPF가 가로채므로, `traceroute`(UDP/ICMP)로는 검증 도구로 부적합. 실제 서비스 포트로 테스트해야 함(`curl`, `nc` 등).

---

## 2. 1차 실증 시도: 잘못된 캡처 포인트

호스트가 아닌 **파드 내부**에서 curl을 실행하고 `cilium_host`를 tcpdump로 관찰한 경우, 아무 패킷도 잡히지 않았다.

```
[root@control-plane]# tcpdump -i cilium_host -nn host 10.42.1.192 or port 80
(캡처 없음)

root@my-nginx-6bcf5977c5-cp4tq:/# curl 10.43.182.79:80
<정상 응답 수신>
```

### 원인

`cilium_host`는 **호스트 root netns가 발신자일 때만** 사용되는 인터페이스다. 파드 내부에서 발생한 트래픽은 그 파드 전용 veth pair(호스트 쪽 `lxcXXXX`)를 통해 나가며 `cilium_host`를 전혀 거치지 않는다. 게다가 이 경우는 파드가 자기 자신이 백엔드인 서비스를 호출한 상황이라, 소켓 레벨 로드밸런싱(cgroup eBPF `connect()` 훅)이 적용되면 패킷 생성 이전에 목적지가 이미 자기 자신으로 치환되어 veth pair조차 거치지 않을 수 있다.

→ 인터페이스를 잘못 짚은 것이지 eBPF 리다이렉션이 안 된 게 아님.

---

## 3. 2차 실증: 호스트에서 curl + cilium_host 캡처

호스트(`control-plane`)에서 직접 curl을 실행하고 `cilium_host`를 캡처.

```
[root@control-plane]# tcpdump -i cilium_host -nn
[root@control-plane]# curl 10.43.182.79:80
```

```
17:57:21.209470 IP 10.42.1.192.80 > 10.42.0.247.51860: Flags [S.], seq ...
17:57:21.210376 IP 10.42.1.192.80 > 10.42.0.247.51860: Flags [.], ack ...
17:57:21.210668 IP 10.42.1.192.80 > 10.42.0.247.51860: Flags [P.], ... HTTP/1.1 200 OK
17:57:21.211349 IP 10.42.1.192.80 > 10.42.0.247.51860: Flags [F.], ...
```

### 해석: 10.42.0.247의 정체

`10.42.0.247`은 `cilium_host` 인터페이스 자신의 IP다. 호스트에서 서비스 트래픽을 보낼 때 Cilium eBPF가:

1. **DNAT**: 목적지 `10.43.182.79:80` → 백엔드 파드 `10.42.1.192:80`
2. **SNAT**: 발신지를 호스트 실제 주소 대신 `cilium_host`의 IP(`10.42.0.247`)로 치환

응답이 반드시 `cilium_host`를 거쳐 돌아오게 하기 위한 앵커링이며, 돌아온 패킷은 다시 역변환(un-SNAT + un-DNAT)되어 curl 프로세스에는 `10.43.182.79:80` 응답처럼 보인다.

이 시점까지는 `enp1s0`(물리 NIC)에 대한 관찰이 없었으므로 "cilium_host만 탔다"고 속단할 여지가 있었음.

---

## 4. 3차 실증: 크로스 노드 여부 확인 및 물리 NIC 관찰

### 4.1 라우팅 테이블의 힌트

```
10.42.0.0/24 via 10.42.0.247 dev cilium_host ...              (MTU 명시 없음 → 기본 1500)
10.42.1.0/24 via 10.42.0.247 dev cilium_host ... mtu 1450
```

`10.42.1.0/24`에만 MTU 1450이 걸려 있음 (1500 − 50). 이 50바이트는 VXLAN 캡슐화 오버헤드(외부 IP 20 + UDP 8 + VXLAN 헤더 8 + 여유)와 일치한다. 즉:

- `10.42.0.0/24` = 이 노드(control-plane)의 로컬 파드 CIDR
- `10.42.1.0/24` = **다른 노드**의 파드 CIDR, VXLAN 터널을 통해서만 도달 가능

백엔드 파드 `10.42.1.192`는 `10.42.1.0/24` 대역이므로 **다른 노드에 위치**한다.

### 4.2 enp1s0 캡처

```
[root@control-plane]# tcpdump -i enp1s0 -nn udp port 8472
[root@control-plane]# curl 10.43.182.79:80
```

```
18:03:02.298648 IP 220.1.12.15.50450 > 220.1.12.16.8472: OTV, flags [I] (0x08), overlay 0, instance 6
    IP 10.42.0.247.50966 > 10.42.1.192.80: Flags [S], seq ...

18:03:02.305393 IP 220.1.12.16.38854 > 220.1.12.15.8472: OTV, flags [I] (0x08), overlay 0, instance 606
    IP 10.42.1.192.80 > 10.42.0.247.50966: Flags [S.], seq ...

... (이하 TCP 3-way handshake, HTTP GET/응답, FIN까지 전체 세션이 캡슐화된 채로 관찰됨)
```

(tcpdump가 VXLAN 포트 8472를 시스코 OTV 프로토콜로 오인식해서 `OTV`로 표시하지만, 실제로는 Cilium이 사용하는 VXLAN 캡슐화 트래픽이다.)

### 해석

- 바깥쪽(outer) 헤더: `220.1.12.15`(이 노드) ↔ `220.1.12.16`(백엔드 파드가 있는 노드), UDP/8472(VXLAN)
- 안쪽(inner) 헤더: 이미 DNAT/SNAT이 끝난 `10.42.0.247:50966 ↔ 10.42.1.192:80`

즉 `cilium_host` 단계에서 eBPF 처리(서비스 IP → 파드 IP 변환)가 끝난 패킷이, 목적지 파드가 원격 노드에 있으므로 VXLAN으로 캡슐화되어 **`enp1s0`를 통해 물리적으로 노드 간 전송**되었음이 확인됨.

---

## 5. 종합 결론

| 단계 | 관찰 지점 | 확인된 사실 |
|---|---|---|
| traceroute 실패 | 호스트 라우팅 | ClusterIP는 라우팅 테이블에 없는 가상 IP → 서비스 정의(TCP/80)와 매칭 안 되는 UDP/ICMP는 eBPF를 안 타고 default gw로 유출 |
| 파드 내부 curl | `cilium_host` (관찰 안 됨) | `cilium_host`는 호스트 발신 트래픽 전용 인터페이스, 파드 발신 트래픽과는 무관 |
| 호스트 curl (동일 노드 가정 시) | `cilium_host` | eBPF가 DNAT(서비스 IP→파드 IP) + SNAT(호스트 주소→`10.42.0.247`) 수행 확인 |
| 호스트 curl (실제로는 크로스 노드) | `enp1s0` | 동일 트래픽이 VXLAN(UDP/8472)으로 캡슐화되어 물리 NIC를 통해 노드 간 전송됨을 확인 |

**최종 정리:**

1. ClusterIP는 커널 라우팅이 아니라 Cilium eBPF의 서비스 맵으로 처리되며, 정의된 protocol/port에 매칭되는 트래픽만 변환 대상이 된다.
2. 변환(DNAT/SNAT) 자체는 `cilium_host`/BPF 데이터패스에서 논리적으로 일어나지만, **백엔드 파드가 원격 노드에 있으면 그 결과물(파드 IP 기준 패킷)은 VXLAN에 캡슐화되어 물리 NIC를 반드시 거쳐 노드 간 전송된다.**
3. 처음 traceroute가 실패했던 것과 이번에 `enp1s0`에서 VXLAN 트래픽이 관찰된 것은 **본질적으로 다른 현상**이다: 전자는 서비스 IP가 변환되지 못한 채 그대로 인터넷으로 새어나간 오작동처럼 보인 상황(사실은 도구 한계)이고, 후자는 서비스 IP가 파드 IP로 완전히 변환된 뒤 정상적인 오버레이 네트워크 경로로 노드 간 라우팅된 정상 동작이다.
4. 결과적으로 kube-proxy replacement(Cilium eBPF)는 의도한 대로 동작하고 있음이 실증됨.