# 2. 아키텍처와 기술 구현

> 1장의 위협 S1(횡적 이동)·S2(외부 유출)·S3(가시성 부재)를 같은 번호로 참조한다. 이 장의 실측은 전부 `02_lab/`의 로컬 실습 결과이고, 실습하지 않은 설계는 [설계 제안]으로 표시한다.

**설계를 요약하면 다음과 같다. 정책은 Git 한 곳에서 결정하고, 각 노드의 커널에서 집행하며, 집행한 자리에서 기록한다.** 통제 단위는 IP가 아니라 워크로드 라벨이다. 적용은 관찰 → 감사 → 집행 → egress 순서로, 단계마다 "막기 전에 무엇이 막힐지 본다".

## 2.1 통제 아키텍처: 배치 · 수집 · 집행 구조 **[설계 제안]**

**결정(PDP)·집행(PEP)·기록을 세 자리에 나눈다.** PDP(정책 결정 지점)는 "무엇을 허용할지"를 정하는 곳, PEP(정책 시행 지점)는 그 결정을 실제 트래픽에 적용하는 곳이다. 제로트러스트 구조의 두 구성요소다. 결정은 한 곳에 모으고 집행은 트래픽이 지나는 모든 노드에 둔다.

![그림 2. 결정·집행·수집의 배치](diagrams/02_architecture.svg)

*그림 2. 정책은 Git 저장소 한 곳에서 결정되고(PDP), 각 노드의 Cilium 에이전트가 eBPF로 집행한다(PEP). Hubble 서버는 에이전트에 내장되어 플로우를 기록하고, Relay가 노드별 기록을 모아 조회·수집 구성요소(SIEM 등)에 넘긴다. 점선은 관찰 결과가 정책 수정으로 되돌아가는 경로다.*

**배치.**

| 역할 | 위치 | 하는 일 |
|---|---|---|
| 결정(PDP) | Git 저장소 + CI | 정책 파일(NetworkPolicy·CiliumNetworkPolicy YAML)이 유일한 정책 원본. PR 게이트가 문법 검사, 금지 패턴(전체 허용 등) 차단, 연결 매트릭스 테스트를 통과시킨 뒤에만 클러스터에 적용한다 |
| 전달 | 쿠버네티스 API 서버 | 정책 리소스를 저장하고 각 노드의 에이전트에 전파한다. 집행 지점이 아니다 |
| 집행(PEP) | 각 노드의 Cilium 에이전트 | 에이전트가 관리하는 eBPF 프로그램이 파드로 들어오고 나가는 모든 트래픽을 커널에서 판정한다. 사이드카 프록시를 거치지 않는다 |
| 기록 | 에이전트 내장 Hubble 서버 | 판정마다 L3/L4 플로우를 남긴다. 집행과 같은 자리에서 기록되므로 "집행은 됐는데 기록이 없다"가 구조적으로 생기지 않는다 |
| 조회·수집 | Hubble Relay → SIEM(보안 로그 통합 분석) | Relay가 노드별 Hubble 서버를 모아 클러스터 단위 조회를 제공한다. 중앙 수집과 보존은 Exporter로 파일에 쓰고 기존 로그 파이프라인으로 보내는 방향이며, 본 로컬 실습 범위에서는 구현하지 않았다 |

**수집하는 정보 — 플로우 한 건마다 "누가, 누구에게, 어느 포트로, 허용됐는가"가 남는다.** 각 플로우 기록의 항목은 시각, 출발·도착 워크로드(네임스페이스/파드 이름과 보안 ID), 포트·프로토콜, 방향(EGRESS/INGRESS), 정책 판정(`ALLOWED`/`DENIED`/`AUDITED`), 실제 처리(`FORWARDED`/`DROPPED`)다. 2.4에서는 이 항목 중 정책 판정과 실제 처리를 보고 정책이 의도대로 동작하는지 확인한다.

**정책 결정은 요청 경로 밖에서 한다.** 각 노드의 에이전트는 Git에서 확정된 정책을 커널에 적재해 두고, 패킷이 지나가는 그 노드에서 허용·차단을 판정한다. 이때 중앙 구성요소에 조회하지 않는다. 따라서 Git·CI·K8s API 서버가 멈춰도 적용된 정책은 계속 집행되고, 영향은 새 정책의 반영이 늦어지는 데 그친다(구조상 판단). 업그레이드로 에이전트가 재시작되는 동안에도 기존 정책은 유지된다(Upgrade Guide, 3.4). 단, L7 프록시를 거치는 연결은 이때 끊긴다. 실습에서도 조회 구성요소(Hubble Relay)를 0개로 줄였을 때 연결 매트릭스 결과는 바뀌지 않았다(2.4 (4)). 정책 결정 지점이 멈춰도 요청 처리가 멈추지 않으므로, 결정을 한 곳에 모아도 단일 장애점이 되지 않는다(1.5).

**집행 기준 — 통제 단위는 IP가 아니라 라벨에서 파생된 보안 ID다.** Cilium은 라벨 조합이 같은 파드에 같은 보안 ID를 부여하고, 정책은 IP가 아니라 이 ID 사이의 허용 관계를 기준으로 집행된다. 실습에서도 CoreDNS 파드 2개가 같은 ID(948)로 기록되었다(`evidence/20261030_03_deny_only_hubble.txt`). 따라서 파드가 재생성되어 IP가 바뀌어도 정책을 고칠 필요가 없다. 1.1의 네 번째 조건(서비스·인프라 구성이 계속 바뀜)은 이렇게 IP가 아닌 보안 ID를 기준으로 삼는 것으로 다룬다.

정책은 세 단계로 구성한다. 기본 거부를 바탕에 두고, 그 위에 범위가 좁은 허용 규칙을 순서대로 더한다.

1. **기본 거부(default-deny)**: 네임스페이스 전체, Ingress·Egress 모두에 적용한다. 적용하면 명시적으로 허용하지 않은 연결이 모두 차단된다.
2. **가용성 예외**: 모든 파드 → kube-system의 CoreDNS로 53/UDP·TCP. default-deny와 함께 가장 먼저 넣어야 하는 예외다. 이 예외가 없으면 서비스 이름 조회가 실패해 서비스 간 호출이 모두 막힌다(2.4의 오차단 사례).
3. **명시 허용**: 실제 호출 관계만 라벨 기준으로 허용한다. 한 경로를 허용하려면 받는 쪽 Ingress와 보내는 쪽 Egress를 모두 열어야 한다. 외부 통신은 기본 차단을 유지하고, 필요한 목적지만 FQDN으로 허용한다.

이 설계는 보안 설계의 기본 원칙 네 가지와 아래처럼 연결된다(Saltzer & Schroeder, 1975).

| 이 설계에서 한 일 | 원칙 | 이 설계에서의 뜻 |
|---|---|---|
| default-deny 위에 필요한 연결만 허용 | 안전한 기본값 (Fail-safe defaults) | 허용한 것만 통과하고 나머지는 막는다 |
| 모든 노드에서 파드가 주고받는 연결을 검사 | 완전한 중재 (Complete mediation) | 모든 연결을 검사한다 |
| 외부로는 꼭 필요한 도메인 하나만 허용 | 최소 권한 (Least privilege) | 일에 필요한 목적지만 연다 |
| 정책은 Git 한 곳에서, 표준 형식으로 관리 | 경제적 메커니즘 (Economy of mechanism) | 정책이 단순해야 한 줄씩 검토할 수 있다 |

- 안전한 기본값: 허용을 빠뜨리면 바로 막힌다. 그래서 실수가 금방 드러난다. 실습의 DNS 오차단이 그 예다(2.4 (3)).
- 완전한 중재: 검사는 연결을 시작할 때 한 번만 한다. 그 뒤의 패킷은 기억해 둔 결과로 통과한다. 원 논문은 권한이 바뀌면 기억해 둔 결과를 다시 확인하라고 한다. 정책을 지운 뒤 이미 열린 연결이 계속 통과하는지는 확인하지 못했다(2.4 (2), 4.4).
- 경제적 메커니즘: 허용하지 않은 통로는 평소 사용 중에는 드러나지 않는다. 그래서 정책을 한 줄씩 검토해야 한다. 그 검토는 정책이 단순할 때만 할 수 있다.


**클라우드 구간으로의 확장 — 방향만 제시하고 구현하지 않았다.** 클러스터 안 플로우(Hubble)와 클라우드 측 플로우 로그(VPC Flow Logs 등)를 같은 필드(시각, 출발지·도착지, 포트, 판정)로 정규화해 한곳에 모으고, 두 로그를 맞춰 보는 상관 분석을 하는 방향이다. 이때 파드 IP는 재생성될 때마다 바뀌므로, 로그에 남은 IP를 그 시각에 해당 IP를 쓰던 워크로드로 되돌리는 변환이 필요하다(4.4).

## 2.2 단계 모델 — 정상 통신을 끊지 않고 집행까지 가는 순서 **[설계 제안, 로컬 실습 재현]**

**정책을 먼저 관찰 모드로 적용해 차단될 연결을 확인하고, 그중에 정상 통신이 없을 때만 집행 모드로 전환한다.** 각 단계의 입력, 출력, 다음 단계로 넘어가는 조건은 아래 표와 같다.

| 단계 | 상태 | 입력 | 출력 | 다음 단계로 가는 조건 |
|---|---|---|---|---|
| 0 관찰 | 정책 없음 | — | 현재 통신 매트릭스(전부 열림) | 기준선 확보 |
| 1 감사 | Policy Audit Mode + 정책 전체 적용 | 허용 목록(화이트리스트) 초안 | Hubble `AUDITED` 플로우 = 집행 모드였다면 차단됐을 연결 | `AUDITED`에 정상 통신이 없고, 허용 경로가 `ALLOWED`로 찍힘 |
| 2 집행 | Audit Mode 해제, default-deny + DNS 허용 + 명시 허용 | 단계 1에서 검증된 허용 목록 | 매트릭스가 기대값과 일치, 차단 경로가 `DROPPED`로 기록 | 허용 경로 전부 성공, 오차단 0 |
| 3 egress | FQDN 기반 외부 허용 추가 | 꼭 나가야 하는 목적지 목록 | 지정 도메인만 통과, 나머지 외부는 계속 차단 | — |

단계 1의 Policy Audit Mode는 Cilium의 공식 기능이다. 이 모드가 켜져 있는 동안에는 정책이 집행되지 않고("no network policy is enforced"), 집행 모드였다면 차단됐을 연결이 `AUDITED`로 기록만 된다. 탐지만 하는 IDS에 해당하고, 모드를 끄면 같은 정책이 IPS처럼 실제로 차단한다. 공식 문서가 이 모드를 운영 환경에 권장하지 않으므로, 단계 1은 기간을 정해 두고 종료한다. 5장의 단계적 적용은 이 순서를 네임스페이스 단위로 반복한다.

## 2.3 핵심 통제의 구현 예시 **[로컬 실습 검증]**

**핵심 통제는 "네임스페이스 전체 거부 + 가용성 예외 + 명시 허용" 세 매니페스트이고, 전부 표준 NetworkPolicy다.** 도메인 기반 egress만 Cilium 전용 리소스를 쓴다.

> **NetworkPolicy란.** 쿠버네티스에 쓰는 방화벽 규칙표다. 방화벽 규칙이 "어느 IP에서 어느 IP로, 몇 번 포트를 허용"이라고 쓰듯, NetworkPolicy는 "어떤 라벨의 파드가 어떤 라벨의 파드로, 몇 번 포트를 보낼 수 있다"고 쓴다. IP 대신 라벨을 쓰므로 파드가 다시 만들어져 IP가 바뀌어도 규칙을 고칠 필요가 없다. 방화벽과 다른 점은 두 가지다.
>
> - **허용 규칙만 있다.** "막아라"라는 규칙은 없다. 대신 어떤 파드의 한 방향(들어오는 Ingress 또는 나가는 Egress)에 규칙이 하나라도 걸리면, 그 방향은 규칙에 적힌 것만 통과하고 나머지는 전부 막힌다. 규칙끼리 충돌하지 않고 합쳐지며, 순서도 없다. 방화벽의 "마지막 줄 전체 거부"가 규칙으로 있는 게 아니라, 규칙이 걸리는 순간 생긴다고 보면 된다.
>
> - **보내는 쪽과 받는 쪽을 따로 연다.** A가 B를 부르려면 A의 Egress와 B의 Ingress가 둘 다 허용해야 한다. 방화벽이 두 대 있을 때 양쪽을 다 열어야 하는 것과 같다.
>
> 규칙표는 선언일 뿐이다. 실제로 패킷을 막는 일은 네트워크 플러그인(CNI, 여기서는 Cilium)이 한다.
>
> 출처: Kubernetes 공식 문서 「Network Policies」 — "A pod is isolated for egress if there is any NetworkPolicy that both selects the pod and has "Egress" in its policyTypes", "Network policies do not conflict; they are additive", "both the egress policy on the source pod and the ingress policy on the destination pod need to allow the connection" (https://kubernetes.io/docs/concepts/services-networking/network-policies/)

**환경.**

| 항목 | 값 |
|---|---|
| 클러스터 | kind 단일 노드, Kubernetes v1.37.0 (3.3의 IPsec 확인만 별도 2노드 클러스터) |
| CNI | Cilium 1.20.1 (kube-proxy replacement), Hubble Relay |
| 서비스 | 네임스페이스 `demo`에 4개 — frontend, auth, api, worker (nginx:alpine) |
| 의도한 호출 관계 | frontend→auth, frontend→api, api→worker 세 경로 |
| worker | 어디로도 나가지 않는다. S1에서 침해를 가정한 비핵심 서비스 |

서비스 4개는 S1·S2(1.3)를 재현하는 최소 구성이다. frontend는 진입점, auth·api는 보호할 핵심 서비스, worker는 침해를 가정한 비핵심 서비스다(그림 3).

![그림 3. 의도한 호출 3경로와 S1·S2 차단 경로](diagrams/03_demo_flows.svg)

*그림 3. 의도한 호출 3경로(초록 실선, TCP 80)와 default-deny로 차단되는 경로 중 S1(worker→auth·api)·S2(worker→외부)(빨강 점선). 파랑 상자는 보호할 핵심 서비스, 빨강 점선 상자는 침해를 가정한 비핵심 서비스다. 단계 2 최종 상태이며, 모든 파드→kube-dns 53과 api→example.com:443 FQDN 예외는 생략했다. 출처 `evidence/20261030_04_final.txt`.*

**허용 규칙표 — 최종 상태(단계 2·3)에서 열려 있는 연결의 전부.** 정책 이름은 실습 클러스터에 적용된 이름 그대로다(`kubectl get networkpolicy`).

| 출발 → 도착 | 포트 | 허용하는 정책 (보내는 쪽 Egress + 받는 쪽 Ingress) |
|---|---|---|
| frontend → auth | TCP 80 | `30-frontend-egress-to-core` + `20-auth-ingress-from-frontend` |
| frontend → api | TCP 80 | `30-frontend-egress-to-core` + `20-api-ingress-from-frontend` |
| api → worker | TCP 80 | `30-api-egress-to-worker` + `20-worker-ingress-from-api` |
| 모든 파드 → CoreDNS | UDP·TCP 53 | `10-allow-dns-egress` (받는 쪽 kube-system에는 정책 없음) |
| api → example.com | TCP 443 | `40-api-egress-fqdn-example` (CiliumNetworkPolicy, 단계 3) |
| 그 밖의 모든 연결 | — | 없음 → `00-default-deny-all`이 모든 파드의 양방향을 선택하므로 거부 |

**정책 파일 (ZIP `manifests/`와 1:1).**

| 파일 | 종류 | 역할 | 위협 대응 |
|---|---|---|---|
| `20-default-deny.yaml` | NetworkPolicy | `podSelector: {}`, Ingress+Egress 전부 거부 | S1·S2·S3 공통 기반 |
| `30-allow-dns.yaml` | NetworkPolicy | 모든 파드 → kube-dns 53/UDP·TCP | 가용성 예외 |
| `40-allow-flows.yaml` | NetworkPolicy ×5 | 허용 3경로의 Ingress 3개 + Egress 2개 | S1 |
| `50-egress-fqdn-example.yaml` | CiliumNetworkPolicy | api → `example.com`:443만 허용 | S2의 예외 |

표준 NetworkPolicy를 기본으로 쓴 이유는 이식성이다. 쿠버네티스 표준 리소스라서 NetworkPolicy를 지원하는 CNI라면 어느 것에서나 같은 매니페스트를 그대로 적용할 수 있고, 나중에 CNI를 바꾸더라도 정책을 다시 쓸 필요가 없다. 표준으로 표현할 수 없는 것(도메인 기반 egress)에만 CiliumNetworkPolicy를 썼다.

**핵심 1 — default-deny: Ingress와 Egress를 모두 기본 차단한다.** `policyTypes`에 Egress가 있고 egress 규칙이 비어 있으므로 DNS 조회까지 막힌다.

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: 00-default-deny-all, namespace: demo }
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
```

**핵심 2 — 명시 허용(S1 통제): 한 경로를 열려면 받는 쪽과 보내는 쪽 정책이 둘 다 필요하다.** 허용 매트릭스의 한 칸(frontend→auth)은 두 정책으로 열린다. 받는 쪽(auth)의 Ingress와 보내는 쪽(frontend)의 Egress다. 선택자는 전부 라벨이고 IP는 없다.

```yaml
# auth: frontend에서 오는 것만 받는다
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: 20-auth-ingress-from-frontend, namespace: demo }
spec:
  podSelector: { matchLabels: { app: auth } }
  policyTypes: [Ingress]
  ingress:
    - from: [{ podSelector: { matchLabels: { app: frontend } } }]
      ports: [{ protocol: TCP, port: 80 }]
---
# frontend: auth, api 로만 나간다
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: 30-frontend-egress-to-core, namespace: demo }
spec:
  podSelector: { matchLabels: { app: frontend } }
  policyTypes: [Egress]
  egress:
    - to:
        - podSelector: { matchLabels: { app: auth } }
        - podSelector: { matchLabels: { app: api } }
      ports: [{ protocol: TCP, port: 80 }]
```

worker에는 Egress 허용 규칙을 두지 않았다. 따라서 default-deny가 worker에서 나가는 트래픽을 전부 차단하고, worker→auth·api(S1)와 worker→외부(S2)는 목적지에 닿기 전에 출발 파드인 worker 쪽에서 막힌다.

**핵심 3 — FQDN egress(S2의 예외): 외부 목적지는 IP가 아니라 이름으로 연다.** FQDN은 `example.com` 같은 완전한 도메인 이름이다. `toFQDNs`가 동작하려면 Cilium이 DNS 응답을 봐야 하므로, DNS egress에 L7 `dns` 규칙을 함께 건다.

```yaml
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: { name: 40-api-egress-fqdn-example, namespace: demo }
spec:
  endpointSelector: { matchLabels: { app: api } }
  egress:
    - toEndpoints:
        - matchLabels: { k8s:io.kubernetes.pod.namespace: kube-system, k8s:k8s-app: kube-dns }
      toPorts:
        - ports: [{ port: "53", protocol: ANY }]
          rules: { dns: [{ matchPattern: "*" }] }
    - toFQDNs: [{ matchName: "example.com" }]
      toPorts: [{ ports: [{ port: "443", protocol: TCP }] }]
```

여기서 L7인 것은 DNS 질의의 이름을 읽는 부분만이다. Cilium은 DNS 응답을 보고 도메인 이름에 해당하는 IP를 알아낸다. 그 IP에 보안 ID를 따로 붙인다. 실제 외부 연결은 그 ID와 포트로 L3/L4에서 막거나 연다. 실습 캡처에서 `example.com`의 응답 IP가 `(world)`가 아니라 `ID:16777217`로 찍히고 판정이 `policy-verdict:L3-L4 EGRESS ALLOWED`인 것이 그 표시다(`evidence/20261030_05_fqdn.txt` 24행). 1.6에서 범위 밖으로 둔 HTTP L7 정책(경로·메서드 검사, 프록시 경유)과는 다른 것이다.

**허용 매트릭스 (최종 기대값).**

| src \ dst | frontend | auth | api | worker | 외부(egress) | DNS |
|---|---|---|---|---|---|---|
| frontend | – | ✅ 80 | ✅ 80 | ✗ | ✗ | ✅ 53 |
| auth | ✗ | – | ✗ | ✗ | ✗ | ✅ 53 |
| api | ✗ | ✗ | – | ✅ 80 | ✗ (FQDN 1건 예외) | ✅ 53 |
| worker | ✗ | ✗ | ✗ | – | ✗ | ✅ 53 |

S1 = worker 행 전체, S2 = 외부 열 전체, S3 = 각 ✗ 칸이 Hubble `DROPPED`로 남는지. 실제 환경에서는 서비스 간 호출이 곧 신용정보의 처리(연계·연동·제공, 1.5)이므로, ✅ 칸은 업무에 필요한 처리 경로이고 ✗ 칸은 처리에 필요 없는데도 기본값으로 열려 있던 경로다.


**검증 스크립트 (`tests/matrix.sh`) — 허용 경로가 열렸는지와 차단 경로가 막혔는지를 한 표에서 본다.** 각 파드 안에서 `wget -T 3`으로 12개 서비스 간 경로, 외부 IP(`1.1.1.1`), DNS 조회를 시도해 OK/BLOCKED를 표로 찍고, 최종 기대값과 다른 칸에 `*`를 붙인다. `tests/hubble-capture.sh`는 판정별(`AUDIT`/`DROPPED`/`FORWARDED`) 플로우를 저장한다.

## 2.4 의도대로 동작하는지 확인하는 방법 **[로컬 실습 검증]**

**세 가지 증거로 확인한다 — 연결 결과(매트릭스), 플로우 기록(Hubble 판정), 패킷(파드 안 tcpdump). 하나만 보면 원인을 잘못 짚을 수 있다(아래 (3)).** 확인한 항목은 네 가지다.

**(1) 적용 전후 매트릭스 — 기대값과 다른 칸 9개 → 0개.** 정책 없음(단계 0)과 최종(단계 2)을 나란히 둔다.

```
# 단계 0, 정책 없음 (evidence/20261030_01_no_policy.txt)
src\dst   frontend  auth      api       worker    egress    dns
frontend  -         OK        OK        OK*       OK        OK
auth      OK*       -         OK*       OK*       OK        OK
api       OK*       OK*       -         OK        OK        OK
worker    OK*       OK*       OK*       -         OK        OK

# 단계 2, default-deny + DNS 허용 + 명시 허용 (evidence/20261030_04_final.txt)
src\dst   frontend  auth      api       worker    egress    dns
frontend  -         OK        OK        BLOCKED   BLOCKED   OK
auth      BLOCKED   -         BLOCKED   BLOCKED   BLOCKED   OK
api       BLOCKED   BLOCKED   -         OK        BLOCKED   OK
worker    BLOCKED   BLOCKED   BLOCKED   -         BLOCKED   OK
```

단계 0의 `*` 9칸은 1장의 "기본값은 전부 허용"의 실측이고, 단계 2에서 그 9칸이 모두 BLOCKED, 허용 3경로와 DNS는 OK다. 외부 열은 `http://1.1.1.1` 요청이며 단계 1 캡처(`evidence/20261030_02_audit_hubble.txt`)에 443 플로우도 보인다. 맥에서 같은 주소를 요청하면 https로 301 리다이렉트하므로(`evidence/20261103_15_redirect.txt`), `wget`이 이를 따라간 것으로 본다.

**(2) 같은 트래픽이 관찰 단계에서는 기록만 되고 집행 단계에서는 차단된다.** 단계 1(Audit Mode)과 단계 2(집행)에서 같은 비인가 요청이 다르게 기록된다.

```
# 단계 1 Audit — 기록만 (evidence/20261030_02_audit_hubble.txt)
demo/frontend-…:57596 (ID:23521) -> demo/worker-…:80 (ID:12279) policy-verdict:none EGRESS AUDITED (TCP Flags: SYN)
demo/frontend-…:57596 (ID:23521) -> demo/worker-…:80 (ID:12279) policy-verdict:none INGRESS AUDITED (TCP Flags: SYN)

# 단계 2 집행 — 차단 (evidence/20261030_04_final_dropped.txt)
demo/worker-…:42838 (ID:12279) <> demo/frontend-…:80 (ID:23521) policy-verdict:none EGRESS DENIED (TCP Flags: SYN)
demo/worker-…:42838 (ID:12279) <> demo/frontend-…:80 (ID:23521) Policy denied DROPPED (TCP Flags: SYN)

# 단계 2 집행 — 허용 경로 (evidence/20261030_04_final_forwarded_tcp.txt)
demo/frontend-…:34766 (ID:23521) -> demo/auth-…:80 (ID:27055) policy-verdict:L3-L4 EGRESS ALLOWED (TCP Flags: SYN)
demo/frontend-…:34766 (ID:23521) -> demo/auth-…:80 (ID:27055) policy-verdict:L3-L4 INGRESS ALLOWED (TCP Flags: SYN)
demo/frontend-…:34766 (ID:23521) -> demo/auth-…:80 (ID:27055) to-endpoint FORWARDED (TCP Flags: SYN)
```

**집행 전에 판단을 내릴 수 있었다.** 허용 목록이 정상 통신을 덮고 있고, 막을 것만 막는다는 판단이다. 단계 1에서 `AUDITED`로 찍힌 서비스 간 경로는 정확히 9개였다. 단계 0 매트릭스의 `*` 9칸과 같은 경로다. DNS와 api→worker는 같은 캡처에서 `L3-L4 ALLOWED`다. 이 판단이 단계 1에서 단계 2로 넘어가는 조건이다(2.2).

단계 2의 차단은 출발 쪽에서 일어난다. 차단 기록에는 `EGRESS DENIED`만 있고 `INGRESS` 판정은 없다. 출발 파드의 egress 허용 목록에 없는 연결이 출발 노드에서 드롭(drop)되어, 패킷이 목적지 파드에 도달하지 않았다는 뜻이다.

반대로 허용 경로에서는 정책 판정 줄이 **첫 SYN에만** 찍힌다. 응답(SYN,ACK)과 이후 패킷은 판정 없이 `FORWARDED`로 지나간다(`04_final_forwarded_tcp.txt` 39~49행). Cilium은 세션 기반 프로토콜에 상태 기반 검사(Stateful Inspection)를 한다. A→B가 허용되면 B→A 응답은 자동으로 허용된다. B가 A로 새 연결을 시작하는 것은 허용되지 않는다(공식 문서 Policy Enforcement). 그래서 응답 방향의 허용 규칙은 따로 쓰지 않는다.

**(3) 오차단 재현 — default-deny만 걸면 DNS 질의가 차단되어 서비스 간 모든 경로가 실패한다.** 단계 2로 가는 중간에 DNS 허용 없이 default-deny만 적용하면 매트릭스가 DNS 열까지 전부 BLOCKED가 된다(`evidence/20261030_03_deny_only.txt`). 이때 Hubble `DROPPED` 캡처에서 서비스 간 TCP 플로우의 `DROPPED` 기록은 0줄이다. `DROPPED`로 기록된 것은 DNS 질의(UDP 53)와 외부 IP로 가는 연결뿐이다. 검증 스크립트(`tests/matrix.sh`)는 서비스 간 경로를 IP가 아니라 서비스 이름으로 요청한다. 그래서 이름 조회가 먼저 실패해 TCP 연결 시도(SYN) 자체가 일어나지 않았다. 즉 이 단계의 서비스 간 BLOCKED는 **DNS 오차단**이다. 서비스 사이의 L3/L4 정책이 막은 것이 아니다.

패킷 수준에서도 같은 결론이다. frontend 파드 안 `tcpdump udp port 53`에는 A·AAAA 질의 4개(2.5초 뒤 재전송 포함)만 있다. 응답은 0개다. 이 질의의 출발 포트(질의를 보낸 frontend 쪽 포트 번호)는 59210이다. Hubble에도 같은 시각, 같은 출발 포트의 질의가 `Policy denied DROPPED (UDP)`로 남아 있다. 두 기록이 같은 질의를 가리킨다는 뜻이다(`evidence/20261030_03_deny_only_packet.txt`).

이 사례가 보여주는 것은 두 가지다. 첫째, 매트릭스의 BLOCKED만 보면 원인을 잘못 짚는다 — 플로우 로그로 "무엇이 어디서 드롭(drop)됐는지"를 봐야 한다. 둘째, 가시성과 통제가 같은 도구에 있어야 오차단 원인 확인이 빠르다. 5.2의 오차단 대응 절차(그림 8)는 이 사례를 그대로 따른다.

tcpdump의 목적지가 kube-dns 서비스 IP가 아니라 CoreDNS 파드 IP(`10.244.0.202`)였는데, kube-proxy replacement의 socket-LB가 `connect` 시점에 서비스 IP를 백엔드 주소로 바꾸기 때문이다(Cilium 공식 문서 "Socket LoadBalancer Bypass in Pod Namespace"). 패킷 캡처로 정책 판정을 추적할 때 서비스 IP가 아닌 파드 IP를 기준으로 봐야 한다는 뜻이다.

변환 표가 iptables가 아니라 Cilium에 있다는 것은 노드에서 직접 확인했다. kube-proxy DaemonSet이 없고, 노드 nat 테이블에 서비스 변환 체인(`KUBE-SERVICES`)이 없으며, Cilium 에이전트의 서비스 목록에 서비스 IP별 백엔드 대응이 있다(`evidence/20261101_13_iptables_nat.txt`).

```
10.96.0.10:53/TCP      ClusterIP   1 => 10.244.0.20:53/TCP    (CoreDNS)
10.96.0.10:53/UDP      ClusterIP   1 => 10.244.0.20:53/UDP    (CoreDNS, 프로토콜별 별도 항목)
10.96.106.220:80/TCP   ClusterIP   1 => 10.244.0.160:80/TCP   (auth)
```
*(`cilium-dbg service list` 출력 10행 중 3행. 괄호는 설명을 위해 덧붙임)*

변환의 단위가 `IP:포트/프로토콜`이므로 포트가 없는 ICMP는 변환되지 않는다. 서비스 이름으로 보낸 ping이 목적지 `(world)`로 찍힌 이유다(4.4, `evidence/20261101_12_icmp.txt`).

**(4) 조회 구성요소(Relay)를 꺼도 집행은 변하지 않는다.** Hubble Relay를 0개로 줄인 상태에서 매트릭스를 다시 돌렸을 때 결과는 Relay 1개일 때와 칸마다 같았고, `hubble observe`만 연결 거부로 실패했다(`evidence/20261030_06_relay_baseline.txt`, `_06_relay_zero.txt`). 확인한 범위는 "Relay(조회 구성요소)를 꺼도 집행은 변하지 않았다"까지다. 에이전트에 내장된 Hubble 서버의 장애 영향은 확인하지 않았다. 5.3에서 다룬다.

이 절에서 확인하지 못한 것은 4.4에 목록으로 정리했다. 지연은 측정하지 않았으며, 측정 방법은 4.2에서 다룬다.
