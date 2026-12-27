# 접근 통제 비교 — 정보보안기사 이론 도구 vs Kubernetes NetworkPolicy · Cilium

- 출처 표시: [교재 0000] 알기사 문항 번호 해설 / [2026 가답안] 2026 실기 복원 가답안 주석 / [매니페스트] `02_lab/manifests/` 주석 / [실습 출력] evidence 파일 / [공식 문서] kubernetes.io 「Network Policies」 원문 (아래 6절에 인용) / [해석]
- 목적: 정보보안기사 범위의 전통적 접근 통제(방화벽·IDS/IPS·ACL 등)가 쿠버네티스·eBPF 환경에서 어떻게 대응되고 달라지는지 정리한 비교 노트다.

## 1. 한 줄 요약
> 전부 "누가 어디로 갈 수 있나"를 정하는 접근 통제지만, **규칙에 없을 때의 기본값**과 **판정 방식**이 서로 다르다.
> TCP Wrapper와 K8s NetworkPolicy(정책 없음)는 기본 허용이라 "먼저 전부 막고 필요한 것만 연다"를 직접 해야 하고, 라우터 ACL은 처음부터 암묵적 deny다.

## 2. 비교표

| 도구 | 어디서 막나 | 무엇으로 고르나 | 규칙에 없으면 | 판정 방식 | 근거 |
|---|---|---|---|---|---|
| TCP Wrapper | 서버 안, 서비스(데몬) 앞 | 서비스명 + IP · 도메인 | **허용** | hosts.allow 먼저 → hosts.deny → 둘 다 없으면 허용 | [교재 0082 · 0084 · 0178 · 0182] |
| xinetd | 서버 안, 슈퍼데몬 | 서비스 블록 + IP(only_from · no_access) · 시간 · 연결 수(cps · instances · per_source) | 허용 | 지시자로 허용/차단 지정 | [교재 0183 · 0185] |
| iptables | 서버 커널 | IP · 포트 · 프로토콜 | 체인 기본 정책(`Chain INPUT (policy DROP)`)에 따름 | 상단부터 순차 검사, 처음 일치하는 규칙의 타깃(ACCEPT/DROP/REJECT) 수행 후 중단 | [교재 0813 · 0860 · 0188 4)] |
| 라우터 ACL · 방화벽 정책표 | 네트워크 장비 | IP · 포트 | **차단** (암묵적 deny ip any any) | 위에서부터 차례로 적용 | [교재 0866 · 0458~0461] [2026 가답안 2회 기사 2 주석] |
| K8s NetworkPolicy | 파드 앞, CNI(Cilium)가 집행 | **라벨** · 네임스페이스 · 포트 (IP 안 씀) | 정책이 파드를 고르지 않으면 **허용** / 고르면 그 방향은 허용된 것만 | 순서 없음, 허용 규칙의 합집합. 표준 정책에 deny 규칙 없음 | [매니페스트 10 · 20] [실습 출력 `20261030_01_no_policy.txt`] [공식 문서] |
| CiliumNetworkPolicy `toFQDNs` | 위와 같음 | **도메인 이름** + 포트 | 위와 같음 | DNS 응답을 보고 이름→IP를 배운 뒤 허용 | [매니페스트 50] [실습 출력 `20261030_05_fqdn.txt`] |

## 3. 연결점 4가지

1. **기본값이 허용이면 먼저 전부 막는다.**
   - TCP Wrapper: hosts.deny `ALL:ALL` + hosts.allow에 허용할 것 [교재 0178 · 0182 보기]
   - 실습: `20-default-deny`(`podSelector: {}`, Ingress+Egress) + `40-allow-flows` [매니페스트 20 · 40]
2. **전부 막을 때 같이 여는 필수 통로가 있다.**
   - 실습: default-deny만 걸면 DNS까지 끊겨 서비스 간 통신이 전부 실패 → `30-allow-dns`(53/UDP·TCP)부터 연다 [매니페스트 30] [실습 출력 `20261030_03_deny_only.txt`]
   - 교재 대응: `ALL : localhost`(로컬은 모든 서비스 허용) [교재 0182] [해석: '필수 예외'라는 점이 같다]
3. **고르는 기준이 IP → 이름으로 옮겨 갔다.**
   - 교재 도구는 거의 IP(대역)로 고르고 TCP Wrapper만 도메인(`.algisa.co.kr`)도 받는다 [교재 0182 해설 표]
   - 실습은 라벨로 고르고 외부는 FQDN으로 연다. 파드 IP는 재시작 시 바뀐다 [매니페스트 10 주석 "IP는 어디에도 쓰지 않는다"] [glossary ClusterIP 항목]
   - [해석] 구성이 계속 바뀌어도 기준이 유지되려면 IP가 아니라 정체(라벨 · 이름)에 정책을 붙여야 한다
4. **방향을 둘 다 열어야 한다.**
   - 실습: 받는 쪽 Ingress + 보내는 쪽 Egress 양쪽을 다 열어야 한다 [매니페스트 40 주석]
   - 교재 대응: iptables INPUT / OUTPUT 체인 [교재 0860 화면], TCP Wrapper · xinetd는 들어오는 쪽만 본다 [해석]

## 4. 헷갈리기 쉬운 점
- "NetworkPolicy도 ACL처럼 위에서부터 적용된다" → 틀림. "Network policies do not conflict; they are additive. … order of evaluation does not affect the policy result." [공식 문서]
- 라우터 ACL은 마지막 deny 줄이 안 보여도 암묵적으로 막힌다 [2026 가답안 2회 기사 2 주석]
- TCP Wrapper는 규칙에 없으면 허용이라 deny `ALL:ALL`을 직접 써야 한다 [교재 0084]
- iptables DROP은 응답 없이 폐기, REJECT는 ICMP 오류 메시지 전송 [교재 0813]

## 5. 스스로 확인할 질문과 답
| 질문 | 답 |
|---|---|
| 정책을 하나도 안 걸면 파드 간 통신은? | 전부 허용 [실습 출력 `20261030_01_no_policy.txt`] |
| default-deny만 걸었더니 서비스 이름으로 아무 데도 못 간다. 왜? | Egress가 비어 DNS 조회까지 막혔기 때문 → DNS 허용을 먼저 [매니페스트 20 · 30] |
| TCP Wrapper와 라우터 ACL의 가장 큰 차이? | 규칙에 없을 때 TCP Wrapper는 허용, ACL은 암묵적 차단 |
| 라벨 기반 정책이 IP 기반보다 나은 상황? | 파드 IP가 재시작마다 바뀌는 환경. 정책이 워크로드 정체를 따라간다 [해석] |

## 6. 공식 문서 원문 (kubernetes.io 「Network Policies」, 2026-10-31 확인)

출처: https://kubernetes.io/docs/concepts/services-networking/network-policies/ (원문은 GitHub kubernetes/website `network-policies.md`에서 읽음)

「The two sorts of pod isolation」
- "By default, a pod is non-isolated for egress; all outbound connections are allowed."
- "A pod is isolated for egress if there is any NetworkPolicy that both selects the pod and has "Egress" in its `policyTypes`"
- "By default, a pod is non-isolated for ingress; all inbound connections are allowed."
- "A pod is isolated for ingress if there is any NetworkPolicy that both selects the pod and has "Ingress" in its `policyTypes`"
- "Network policies do not conflict; they are additive." / "Thus, order of evaluation does not affect the policy result."
- "For a connection from a source pod to a destination pod to be allowed, both the egress policy on the source pod and the ingress policy on the destination pod need to allow the connection."

「What you can't do with network policies (at least, not yet)」
- "The ability to explicitly deny policies (currently the model for NetworkPolicies are deny by default, with only the ability to add allow rules)."

[해석] 공식 문서의 "deny by default"는 "정책이 파드를 고른 뒤"의 이야기다. 고르는 정책이 하나도 없으면 non-isolated(전부 허용)이므로, 비교표의 "규칙에 없으면" 칸은 두 단계로 적었다.
