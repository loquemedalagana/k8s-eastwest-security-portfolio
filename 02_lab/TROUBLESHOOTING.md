# 로컬 실습 트러블슈팅 및 검증 정정 기록

> `kind + Cilium + Hubble` 로컬 실습(2026.10.29–11.03)과 문서 검증 과정에서 겪은 장애·오탐·해석 정정 기록이다.
> 형식: 증상 → 원인 → 해결 → 배운 것 → 증거/관련.

## 요약 — 사건에서 나온 교훈 세 줄
1. **결과만 보지 말고 원인 기록을 같이 본다.** BLOCKED·Ready·OK 같은 결과는 원인을 말하지 않는다. Hubble 판정(`policy-verdict`, `DROPPED`)과 응답 종류(RST인가 무응답인가)를 같이 본다. (T3, T9)
2. **조회 창이 기록의 전부가 아니다.** `--last N` 은 버퍼 끝 N줄일 뿐이다. 전수가 필요하면 캡처를 먼저 켠다. (T4, T7)
3. **내 예측과 인용은 원문으로 확인한다.** 가설·예측·조문 번호 모두 한 번씩 틀렸다. 틀린 것을 지우지 않고 남겨 두면 그게 공부 거리가 된다. (T2, T11, T15)

## 목록
| # | 날짜·단계 | 한 줄 | 분류 |
|---|---|---|---|
| T1 | 10/30 · 3-1 | 첫 tcpdump 캡처가 질의 전에 끝나 0 패킷 | 도구 사용 |
| T2 | 10/30 · 3-1 | 가설 정정 — 목적지가 서비스 IP가 아니라 CoreDNS 파드 IP | 예측 오류 |
| T3 | 10/30 · 3 | 전부 BLOCKED를 L3/L4 차단으로 볼 뻔 — 실제는 DNS 오차단 | 오독 |
| T4 | 10/30 · 4 | `--last 40` 이 DNS 플로우로 채워져 허용 TCP가 안 잡힘 | 조회 창 |
| T5 | 10/30 · 6 | Relay 0개에서 port-forward 끊김, 복구 명령 누락 위험 | 도구 사용 |
| T6 | 10/30 | matrix.sh 표에 stderr가 섞임 | 스크립트 |
| T7 | 10/30→11/1 · 8 | 차단 기록 5/9 → 9/9 (조회 창. 12·13-1에서도 반복) | 조회 창 |
| T8 | 11/1 · 9 | `--to-pod` 와 `--namespace` 동시 사용 불가 | 도구 사용 |
| T9 | 11/1 · 9 | 헬스체크 `connection refused` — 정책 차단 아님(RST vs 무응답) | 오독 |
| T10 | 11/1 · 10a | 반영 시간이 측정 해상도보다 빨라 숫자가 의미 없음 | 측정 설계 |
| T11 | 11/1 · 10b | 예측 오류 — DNS 정책(30)이 모든 파드 Egress를 선택하는 걸 놓침 | 예측 오류 |
| T12 | 11/1 · 10c | `kubectl run --rm -i` 출력이 두 번 찍힘 | 도구 사용 |
| T13 | 11/1 · 13 | `cilium-dbg service list` 에 네임스페이스가 없어 grep 실패 | 도구 사용 |
| T14 | 11/1 · 13-1 | `kubectl debug` 가 Deployment 불가, `-i` 출력 누락 | 도구 사용 |
| T15 | 11/1 · 문서 | 인용하던 제15조②3호가 2025.2 개정으로 없어진 조문 | 인용 오류 |
| T16 | 11/1 · 기록 | 체크 표시만 보고 "이미 보낸 원문"이라 판단 (Claude) | 기록 불일치 |

---

## 10/30

### T1. 첫 tcpdump 캡처가 0 패킷 (3-1단계)
- 증상: 임시 컨테이너 `-c pcap` 으로 30초 캡처했는데 패킷 0개.
- 원인: 첫 실행은 netshoot 이미지 다운로드 시간이 걸린다. 캡처 타이머가 질의(nslookup)보다 먼저 시작돼서 질의 전에 끝났다.
- 해결: 이름을 바꿔(`-c pcap2`) 다시 캡처. 결과는 2차 캡처.
- 배운 것: 임시 컨테이너는 파드가 다시 만들어질 때까지 파드 정의에 남는다(매트릭스에는 영향 없음). 같은 이름으로 다시 붙일 수 없으므로 다시 돌릴 땐 이름을 바꾼다.
- README 원문: "1차 캡처(`-c pcap`)는 질의 전에 끝나 0 패킷. 결과는 2차(`-c pcap2`)." / "임시 컨테이너는 파드가 다시 만들어질 때까지 파드 정의에 남는다(매트릭스에는 영향 없음). 다시 돌릴 땐 `-c pcap2` 처럼 이름을 바꾼다."
- 증거: `evidence/20261030_03_deny_only_packet.txt`

### T2. 가설 정정 — tcpdump 목적지는 서비스 IP가 아니라 CoreDNS 파드 IP (3-1단계)
- 실행 전 가설: 정책 판정과 서비스 주소 변환이 호스트 쪽 veth(`lxc*`)의 eBPF에서 일어나므로, 파드 eth0 에는 `10.96.0.10.53`(kube-dns 서비스 IP)으로 가는 질의만 보이고 응답은 없다.
- 결과: "질의만 있고 응답 없음"은 가설대로(A·AAAA 질의 4개, 2.5초 뒤 재전송 포함, 응답 0개. 같은 시각 Hubble 에 같은 포트 59210 의 `Policy denied DROPPED (UDP)`). 그런데 목적지가 `10.96.0.10`(서비스 IP)이 아니라 `10.244.0.202` = CoreDNS 파드 `coredns-559f6c778d-lsc95` 의 IP였다.
- 원인(공식 문서 10/30 확인): kube-proxy replacement 의 socket-LB 가 `connect`(TCP, connected UDP) 시점에 서비스 IP 를 백엔드로 바꾼다 — "the corresponding kernel socket is actually connected to the backend address and therefore no additional lower layer NAT is required". 패킷이 eth0 에 나올 때 이미 파드 IP 다. https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/ (Socket LoadBalancer Bypass in Pod Namespace)
- 11/1 추가 확인: 노드 iptables nat 테이블에 `KUBE-SERVICES` 없음, 변환 표는 `cilium-dbg service list` 에 있음(`20261101_13_iptables_nat.txt`, 2.4 (3)).
- 배운 것: 패킷 캡처로 정책 판정을 추적할 때 서비스 IP가 아니라 파드 IP 를 기준으로 본다. kube-proxy 방식에서 익힌 "서비스 IP가 캡처에 보인다"는 감각이 통하지 않는다.
- 증거: `evidence/20261030_03_deny_only_packet.txt`, `evidence/20261030_03_coredns_ip.txt`
- 당시 대비책(쓰지 않음): ① `kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg monitor --type drop` (eBPF 드롭 지점의 "Policy denied" 패킷 요약) ② `kubectl debug node/sec-lab-control-plane` 로 호스트 쪽 `lxc*` 인터페이스 캡처.

### T3. 매트릭스 전부 BLOCKED를 L3/L4 차단으로 오진할 뻔 — 실제는 DNS 오차단 (3단계)
- 증상: default-deny 만 걸었더니 매트릭스 전부 BLOCKED, dns 열도 BLOCKED. "서비스 간 차단이 걸렸다"로 읽힌다.
- 원인: `03_deny_only_hubble` 의 DROPPED 는 udp/53 과 1.1.1.1:80 뿐이고 서비스 간 TCP 드롭은 없었다. matrix.sh 는 서비스 이름으로 요청하므로 이름 조회가 먼저 막혀 SYN 이 나가지 않는다.
- 결론: 이 단계의 서비스 간 BLOCKED 는 DNS 오차단의 2차 증상이고, 서비스 간 L3/L4 차단 증거는 4단계 `04_final_dropped` 다.
- 배운 것: 결과(BLOCKED)와 원인(무엇이 어디서 버려졌나)은 다른 기록에서 본다. 이 사례가 4.3 테스트 규칙과 5.2 오차단 대응 절차의 근거가 됐다.
- 증거: `evidence/20261030_03_deny_only.txt`, `evidence/20261030_03_deny_only_hubble.txt`

### T4. `--last 40` 이 DNS 플로우로 채워져 허용 TCP가 안 잡힘 (4단계)
- 증상: `hubble-capture.sh FORWARDED` 결과(`04_final_forwarded`)에 허용 3경로 TCP 가 없다.
- 원인: 캡처가 매트릭스 뒤 `--last 40` 이라 최근 40줄이 DNS 플로우로 채워졌다.
- 해결: 보충 캡처 `04_final_forwarded_tcp` — 5단계 뒤 50 을 지워 4단계 상태로 돌린 다음, 매트릭스 + `hubble observe --protocol tcp --verdict FORWARDED --last 1000`. 허용 3경로만 `EGRESS ALLOWED` → `INGRESS ALLOWED` → `to-endpoint FORWARDED`(SYN~FIN).
- 배운 것: 프로토콜·판정으로 먼저 거르고 창을 넓힌다. T7 과 같은 계열.
- 증거: `evidence/20261030_04_final_forwarded.txt`, `evidence/20261030_04_final_forwarded_tcp.txt`

### T5. Relay 0개에서 port-forward 가 끊기고, 복구 명령이 빠질 위험 (6단계)
- 증상: Relay 를 0개로 줄이면 `hubble observe` 가 `127.0.0.1:4245: connect: connection refused`. 명령이 멈춰 있을 때 Ctrl+C 를 누르면 같은 블록의 마지막 두 줄(`scale --replicas=1`, `rollout status`)이 실행되지 않는다.
- 원인: Relay 파드가 없어져 port-forward 대상이 사라졌다.
- 해결: 복구 두 줄을 직접 다시 실행하고, port-forward 를 다시 켠다. Relay 복구 1/1 은 실행 터미널의 `kubectl -n kube-system get deploy hubble-relay` 출력으로 확인(evidence 없음).
- 결과: 두 매트릭스 동일(`06_relay_baseline` 1/1, `06_relay_zero` 0/0) — 조회 계층을 꺼도 집행은 그대로.
- 배운 것: "끄는 실험"은 복구 단계를 블록 밖에 따로 두거나, 실패해도 이어지게(`;`) 써야 한다.
- 증거: `evidence/20261030_06_relay_baseline.txt`, `evidence/20261030_06_relay_zero.txt`

### T6. matrix.sh 표에 stderr가 섞임 (10/30 14:18 스크립트 수정)
- 증상: 3-1 임시 컨테이너(pcap, pcap2)가 붙은 뒤 `Defaulted container "web"…` 와 차단 칸의 `command terminated with exit code 1` 이 표에 섞였다.
- 해결: `probe`·dns 의 `kubectl exec` 에 `-c web` 과 `2>/dev/null` 추가. 판정 로직·기대값은 그대로.
- 검증: 수정 후 같은 4단계 정책 상태에서 판정이 같음 — `20261030_06_matrix_fixed_check.txt` ↔ `20261030_04_final.txt`.
- 남은 영향: 그 이전 evidence 는 수정 전 스크립트로 생성. 그중 `2>&1` 로 저장한 `04_final_forwarded_tcp`, `06_relay_baseline`, `06_relay_zero` 에는 위 stderr 줄이 섞여 있다. 값은 OK/BLOCKED 칸으로 읽는다. evidence 원본은 고치지 않는다.
- 한계: kubectl 자체 오류(클러스터 접속 실패 등)도 화면에 안 나오고 BLOCKED 로만 보인다 → README 「막혔을 때」의 "전부 BLOCKED 인데 정책이 없음" 항목으로 확인.

---

## 11/1

### T7. 차단 기록 5/9 → 9/9 (8단계)
- 증상: 10/30 `04_final_dropped` 에 비인가 9경로 중 5경로만 있었다. "차단은 됐는데 기록이 빠졌나?"
- 원인: 기록 누락이 아니라 조회 방식. 매트릭스가 끝난 뒤 `--last 40` 으로 최근 40줄만 봤다.
- 해결: `hubble observe --follow … &` 로 캡처를 **먼저** 켜고 매트릭스를 돌림 → 9쌍 전부, 쌍마다 3줄. 파일 78줄 = 13경로 × SYN 3회 × 2줄(DENIED + DROPPED).
- 반복: 12단계(ping 6회인데 `--last 10` 에 5쌍만), 13-1단계(SYN 24줄인데 `--last 15`)에서 같은 현상.
- 배운 것: 운영에서 중앙 수집(Exporter)이 필요한 이유와 같다. 조회 창 밖은 "없는 기록"처럼 보인다.
- 증거: `evidence/20261101_08_full_dropped.txt`, `_08_full_matrix.txt`

### T8. `hubble observe` 의 `--to-pod` 와 `--namespace` 는 같이 못 쓴다 (9단계)
- 증상: `invalid argument "demo/frontend" for "--to-pod" flag: filters --to-pod and --namespace cannot be combined`
- 원인: `--to-pod demo/frontend` 가 이미 네임스페이스를 포함한다. `--from-pod` 도 같다.
- 해결: `--namespace` 를 빼고 `--to-pod demo/frontend` 만. 같은 실습의 `--from-identity 1` 은 `--namespace` 와 같이 써도 동작했다.
- 증거: `evidence/20261101_09_platform_probe.txt` (오류 줄과 보충 조회가 같이 남아 있음)

### T9. 헬스체크 Warning `connection refused` 를 정책 차단으로 오해할 수 있다 (9단계)
- 증상: Pod 는 `Ready True` 인데 이벤트에 `Readiness probe failed: … connect: connection refused` 1건.
- 원인: 파드가 막 떠서 nginx 가 80번을 열기 전이었다. `connection refused` = 상대가 **RST** 로 거절(도착은 했음). 정책 차단이면 응답이 없어 **timeout** 이 난다.
- 배운 것: 응답 종류로 원인을 가른다 — SYN/ACK(open) / RST(closed) / 무응답(filtered). nmap 상태 세 가지와 같다(13-1·13-2).

### T10. 반영 시간을 재려 했는데 해상도보다 빨랐다 (10a단계)
- 증상: apply → OK 0.2초, delete → BLOCKED 2.2초. 반복 루프가 한 번도 돌지 않았다(각 1줄).
- 원인: 첫 요청에서 이미 반영돼 있었다. 2.2초는 "막혔다" 판정에 2초 타임아웃이 필요해서 생긴 값이다.
- 처리: 문서에 초 단위 수치를 쓰지 않고 "직후 첫 요청에서 반영(측정 해상도 이하)"으로 썼다(4.2 (c), 5.1).
- 배운 것: 측정 전에 측정 도구의 해상도를 먼저 따진다. 숫자 칸을 미리 만들어 두면 숫자를 억지로 채우고 싶어진다.
- 증거: `evidence/20261101_10_rollback_narrow.txt`

### T11. 예측 오류 — default-deny만 지우면 열릴 줄 알았던 경로가 안 열렸다 (10b단계)
- 예측(README·day3 뼈대): auth·worker 의 Egress 를 선택하는 정책이 없으니 auth→frontend, worker→frontend, 두 파드의 외부가 열린다.
- 결과: 매트릭스가 20 삭제 전과 칸 하나까지 같았다.
- 원인: `30-allow-dns.yaml` 이 `podSelector: {}` + `policyTypes: [Egress]` 라 **모든 파드의 Egress 를 선택**한다. 그래서 default-deny 를 지워도 Egress 는 "DNS + 명시 허용만"으로 남는다.
- 추가 확인(10c): 실제로 열린 것은 어떤 정책도 선택하지 않게 된 frontend 의 Ingress — 다른 네임스페이스에서 frontend 로 BLOCKED → OK.
- 배운 것: NetworkPolicy 에서 거부는 규칙이 아니라 "선택됐다"의 부작용이다. 정책 파일 하나의 의미는 다른 파일들과 같이 봐야 한다. 롤백 단위가 "정책 파일 묶음 전체"인 근거(5.1).
- 증거: `evidence/20261101_10_rollback_full.txt`, `_10_rollback_crossns.txt`, day3 3절 (3)(틀린 예측 원문 보존)

### T12. `kubectl run --rm -i` 출력이 두 번 찍혔다 (10c단계)
- 증상: `without 20: OK` 다음 줄에 `OK` 가 한 번 더.
- 원인(추정): 컨테이너가 빨리 끝나 attach 를 놓치면 kubectl 이 로그를 다시 출력한다.
- 영향: 판정 값은 같다(OK). 출력만 중복.
- 증거: `evidence/20261101_10_rollback_crossns.txt`

### T13. `cilium-dbg service list` 를 네임스페이스로 grep 했더니 안 걸린다 (13단계)
- 원인: 출력에 네임스페이스나 서비스 이름이 없다(`ID`, 서비스 IP:포트/프로토콜, 타입, 백엔드만).
- 해결: `grep -E "ID|10.96"` (헤더 + 서비스 IP 대역).
- 덤: 출력의 키가 `IP:포트/프로토콜` 이라 CoreDNS 가 53/TCP, 53/UDP 두 줄로 따로 있다 → 포트 없는 ICMP 는 변환 대상이 아니다(12단계 ping 이 `(world)` 였던 이유).
- 증거: `evidence/20261101_13_iptables_nat.txt`

### T14. `kubectl debug` 가 Deployment 를 받지 않고, `-i` 로는 출력을 놓친다 (13-1단계)
- 증상 1: `error: "apps/v1, Kind=Deployment" not supported by debug`
- 원인 1: `kubectl debug` 는 파드·노드만 대상으로 받는다. → 파드 이름을 jsonpath 로 구해서 넘김.
- 증상 2: `nmap --version` 을 `-i -q` 로 돌렸더니 출력 없이 끝남(12초 — 대부분 이미지 다운로드).
- 원인 2: 명령이 너무 빨리 끝나 attach 전에 출력이 지나갔다. 출력은 로그에 남아 있다.
- 해결: `-c scan1` 로 이름을 붙여 띄우고 `kubectl logs -f <pod> -c scan1` 로 끝까지 따라간다. 권한은 `--profile=netadmin`(SYN 스캔에 raw 소켓 필요).
- 배운 것: 임시 컨테이너는 같은 파드의 네트워크를 공유하므로 출발 신원이 그 파드(worker) 그대로다 — "침해된 파드에 도구를 올린" 상황 재현.
- 증거: `evidence/20261101_13-1_portscan_deny.txt`, `_13-2_portscan_nopolicy.txt`

### T15. 인용하던 조문이 현행 규정에 없었다 (문서, 5.4·5.5)
- 증상: 5.4·5.5 가 "전자금융감독규정 제15조제2항제3호(보안정책 승인·변경·삭제 이력 기록·보관)"를 인용하고 있었다. 출처는 2차 자료(itwiki).
- 원인: 2025.2.5 개정으로 제15조제2항이 각 호 없이 "금융감독원장이 정하는 사항을 준수"로 바뀌었다. 2차 자료가 옛 조문이었다.
- 발견: 2026.7.15 시행본 원문 PDF 직접 대조.
- 해결: 1차 근거를 ISMS-P 인증기준 2.9.4("보안정책(룰셋) 등록·변경·삭제" 로그, 2023.11 안내서 원문)로, 보조 근거를 전자금융감독규정 제15조제3항·제4항·제18조로 교체. "세칙으로 옮겨졌다"는 추정 표현도 삭제.
- 배운 것: 법규는 시행일이 적힌 원문으로 확인한다. 2차 자료는 조항을 찾는 데만 쓴다.
