# 부록

## A. 프로젝트 구성

이 프로젝트는 본문(0~5장 + 부록), 로컬 실습 코드(`02_lab/`), 다이어그램 소스(`03_writing/diagrams/`), 문서 빌드 스크립트(`04_build/`)로 구성되어 있다. 실습을 재현하려면 `02_lab/README.md`부터 본다. 전체 파일은 공개 저장소(<https://github.com/loquemedalagana/k8s-eastwest-security-portfolio>)에서 확인할 수 있다. 실습과 설계는 김승원이, 컴플라이언스 부분(1.5, 5.5)은 박강혁이 맡았다.

```
k8s-eastwest-security-portfolio/
├── 01_reference/               공식 문서 인용, 컴플라이언스 매핑, 보안기사 이론 ↔ K8s 비교
├── 03_writing/                 본문 마크다운(0~5장 + 부록) 및 다이어그램
├── 02_lab/
│   ├── README.md               실습 단계별 명령·기대 결과·증거 파일 (재현 안내)
│   ├── TROUBLESHOOTING.md      실습 중 겪은 장애·오탐·정정 기록 (T1~T15)
│   ├── setup.sh / teardown.sh  클러스터 생성·삭제 (kind + Cilium + Hubble + 샘플 서비스)
│   ├── kind-config.yaml        기본 CNI를 끈 단일 노드 클러스터 설정
│   ├── kind-config-ipsec.yaml  14단계(IPsec 확인) 전용 2노드 클러스터 설정
│   ├── manifests/              정책·샘플 서비스 (B)
│   ├── tests/                  연결 매트릭스·플로우 캡처 스크립트, 롤백 확인용 임시 정책 (B)
│   └── evidence/               실습 출력 원본 35개 + SHA256SUMS (C, D)
└── 04_build/                   HTML/PDF 포트폴리오 빌드 스크립트 및 표지
```

## B. 매니페스트와 스크립트 **[로컬 실습 검증]**

| 파일 | 역할 | 본문 |
|---|---|---|
| `manifests/00-namespace.yaml` | 실습 네임스페이스 `demo` | — |
| `manifests/10-apps.yaml` | 샘플 서비스 4개(frontend, auth, api, worker; nginx:alpine). 정책은 라벨 `app=<이름>`으로만 대상을 고른다 | 2.3 |
| `manifests/20-default-deny.yaml` | 네임스페이스 전체 default-deny (Ingress·Egress) | 2.1, 2.3 |
| `manifests/30-allow-dns.yaml` | 가용성 예외 — 모든 파드 → CoreDNS 53/UDP·TCP | 2.1, 2.4 (3) |
| `manifests/40-allow-flows.yaml` | 명시 허용 3경로, 받는 쪽 Ingress + 보내는 쪽 Egress 5장 | 2.3 |
| `manifests/50-egress-fqdn-example.yaml` | CiliumNetworkPolicy — api → `example.com:443`만 FQDN으로 허용 | 2.3, 3.2 |
| `tests/matrix.sh` | 서비스 간 12경로 + 외부 + DNS 연결 매트릭스. 허용 쌍과 차단 쌍을 둘 다 검사하고 최종 기대값과 다르면 `*` 표시 | 2.4, 4.3 |
| `tests/hubble-capture.sh` | 판정(verdict)별 Hubble 플로우 캡처 | 2.4 |
| `tests/99-tmp-allow-worker-api.yaml` | 롤백 확인용 임시 정책 2장(worker → api). **운영 정책이 아니다** | 4.2 (c), 5.1 |

## C. 재현 방법 요약

필요한 도구: Docker, kind(0.33.0), kubectl, cilium-cli(0.20.1, Cilium 1.20.1 설치), hubble CLI(1.20.2). 실습 환경은 kind 단일 노드(쿠버네티스 v1.37.0, kube-proxy replacement)다. 14단계만 별도 2노드 클러스터(`kind-config-ipsec.yaml`)에서 IPsec을 켜고 실행한다.

1. `./setup.sh` — 클러스터, Cilium, Hubble, 샘플 서비스. 다른 터미널에서 `cilium hubble port-forward`를 켜 둔다.
2. 0~6단계 — 정책 없음 → 관찰(Policy Audit Mode) → default-deny만 → 최종 정책 → FQDN egress → Hubble Relay 0개.
3. 8~13-2단계 — 차단 기록 전수, 플랫폼 트래픽, 롤백 세 가지, FQDN 정책 삭제 후 복귀, ICMP, 서비스 NAT 위치, 포트 스캔 전후.
4. `./teardown.sh`
5. 14단계 — 2노드 클러스터에 IPsec을 켠 Cilium을 설치하고, 노드 사이 링크·파드 안 캡처와 default-deny 판정을 확인한다. 14-4에서 같은 노드의 다른 파드도 같은 SA로 암호화되는지 확인한 뒤 클러스터를 지운다.

단계별 명령과 기대 결과는 `02_lab/README.md`에 있다. 출력은 `evidence/날짜_단계_설명.txt`로 저장된다. 검증 시점 evidence 파일의 SHA-256 해시는 `02_lab/evidence/SHA256SUMS`에 있다. `02_lab/evidence/`에서 `shasum -a 256 -c SHA256SUMS`로 파일이 바뀌지 않았는지 확인할 수 있다.

## D. 증거 파일 지도

| 단계 | 파일 (`02_lab/evidence/`) | 보여 주는 것 | 본문 |
|---|---|---|---|
| 0 | `20261029_00_setup_status.txt`, `20261101_00_setup_status.txt` | 도구·클러스터 버전과 상태 (두 실습일의 환경이 같음) | C |
| 1 | `20261029_01_no_policy.txt`, `20261030_01_no_policy.txt` | 정책 없음 — 서비스 간 12경로·외부 전부 열림 (10/30은 같은 결과 재실행) | 1.3, 2.4, 4.1 |
| 2 | `20261030_02_audit_matrix.txt`, `_02_audit_hubble.txt` | 관찰 모드 — 매트릭스는 전부 OK, 막혔을 9경로가 `AUDITED` | 2.2, 2.4 |
| 3 | `20261030_03_deny_only.txt`, `_03_deny_only_hubble.txt`, `_03_deny_only_packet.txt`, `_03_coredns_ip.txt` | default-deny만 — DNS 오차단(udp/53만 드롭, 질의 4·응답 0, 목적지는 CoreDNS 파드 IP) | 2.4 (3), 4.3 |
| 4 | `20261030_04_final.txt`, `_04_final_dropped.txt`, `_04_final_forwarded.txt`, `_04_final_forwarded_tcp.txt` | 최종 정책 — 허용 3경로만 통과, 비인가는 출구에서 `DROPPED`, 판정은 첫 SYN에만 | 2.4, 4.1 |
| 5 | `20261030_05_fqdn.txt` | FQDN egress — `example.com` OK, `1.1.1.1` BLOCKED, DNS 프록시 경유 | 2.3, 3.2 |
| 6 | `20261030_06_relay_baseline.txt`, `_06_relay_zero.txt`, `_06_matrix_fixed_check.txt` | 조회 구성요소(Relay) 0개에도 매트릭스 동일 / 스크립트 수정 전후 판정 동일 | 2.4 (4), 5.3 |
| 8 | `20261101_08_full_matrix.txt`, `_08_full_dropped.txt` | 차단 시도 9경로 전부 기록(9/9) | 4.2 |
| 9 | `20261101_09_platform_probe.txt` | kubelet 헬스체크가 host 신원 예외로 통과 | 4.2, 4.4, 5.1, 그림 6 |
| 10 | `20261101_10_rollback_narrow.txt`, `_10_rollback_full.txt`, `_10_rollback_crossns.txt` | 좁은 허용은 첫 요청에 반영 / default-deny만 삭제 시 내부 불변·타 네임스페이스 → frontend 열림 | 4.3, 5.1, 그림 7 |
| 11 | `20261101_11_fqdn_revert.txt` | FQDN 정책 삭제 후 새 연결 차단 | 4.4 |
| 12 | `20261101_12_icmp.txt` | ICMP 전부 차단, 서비스 IP는 `(world)` | 4.4, 2.4 (3) |
| 13 | `20261101_13_iptables_nat.txt` | kube-proxy·`KUBE-SERVICES` 없음, 변환 표는 Cilium | 2.4 (3), 3.4 |
| 13-1, 13-2 | `20261101_13-1_portscan_deny.txt`, `_13-2_portscan_nopolicy.txt` | 같은 SYN 스캔 — 정책 적용 시 모든 포트 `filtered` / 정책 없음 80 `open`, 443·8080 `closed` | 4.1, 5.2, 그림 5 |
| 14 | `20261103_14_ipsec_setup.txt`, `_14_ipsec_wire.txt`, `_14_ipsec_direction.txt`, `_14_ipsec_policy.txt` | 2노드 IPsec — SA `esp ... mode tunnel`, 노드에서 나가는 패킷은 ESP만, IKE(500·4500) 0건, 파드 안 평문, 암호화 상태에서도 default-deny `DROPPED` | 3.3, 4.4, 그림 4 |
| 14-4 | `20261103_14-4_ipsec_samesa.txt` | 같은 노드의 두 파드(frontend·other) 요청이 같은 SA(SPI 3)로 암호화 — SA 패킷 수 154→180→200, Hubble 보안 ID는 서로 다름(45396·36047) | 3.3, 그림 4 |
| 15 | `20261103_15_redirect.txt` | 클러스터 밖 맥에서 `curl -sI http://1.1.1.1` — `301`, `Location: https://1.1.1.1/` (외부 열 443 플로우의 해석 근거, 파드 안 캡처 아님) | 2.4 |

## E. 참고 자료

**Cilium 공식 문서** (docs.cilium.io, 1.20 — 11/3 stable 1.20.4에서 확인)

- Introduction to Cilium & Hubble — https://docs.cilium.io/en/stable/overview/intro/ (2.1, 3.2)
- Component Overview — 에이전트·Hubble 서버(에이전트 내장)·Relay 구조 (2.1, 3.2, 3.4) — https://docs.cilium.io/en/stable/overview/component-overview/
- Identity-Based — 라벨에서 파생한 보안 ID (3.2) — https://docs.cilium.io/en/stable/security/network/identity/
- Policy Enforcement — 세션 기반 프로토콜의 상태 기반 집행 (2.4 (2)) — https://docs.cilium.io/en/stable/security/network/policyenforcement/
- Creating Policies from Verdicts — Policy Audit Mode (2.2, 3.2, 3.3, 4.4, 5.1) — https://docs.cilium.io/en/stable/security/policy-creation/
- DNS-based policies — FQDN egress (2.3, 3.2) — https://docs.cilium.io/en/stable/security/dns/ , https://docs.cilium.io/en/stable/security/policy/layer3/#dns-based
- Kubernetes without kube-proxy — socket-LB (2.4 (3), 3.4) — https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/#socket-loadbalancer-bypass-in-pod-namespace
- Upgrade Guide (Upgrade Impact) — 에이전트 재시작 중 기존 정책 유지 (2.1, 3.2, 3.4, 5.3) — https://docs.cilium.io/en/stable/operations/upgrade/#upgrade-impact
- Configuring Hubble exporter — 플로우 파일 기록 (2.1, 3.4, 5.3) — https://docs.cilium.io/en/stable/observability/hubble/configuration/export/
- Command reference `cilium-agent` — `--allow-localhost` 기본값 `auto` (4.2, 5.1) — https://docs.cilium.io/en/stable/cmdref/cilium-agent/
- IPsec Transparent Encryption — 같은 노드 안 미암호화, Secret의 사전 공유 키, 터널당 복호화 코어 1개 (3.3, 4.4) — https://docs.cilium.io/en/stable/security/network/encryption-ipsec/ . 터널별 키(per-tunnel keys)는 v1.16 문서 기준 — https://github.com/cilium/cilium/blob/v1.16.2/Documentation/security/network/encryption-ipsec.rst

**쿠버네티스 공식 문서**

- Network Policies — NetworkPolicy의 격리 규칙(선택되면 그 방향은 허용 규칙만 통과), 규칙의 합집합, 양쪽 허용 필요 (2.3, 4.3, 5.1) — https://kubernetes.io/docs/concepts/services-networking/network-policies/

**대안 비교 — Calico (docs.tigera.io)**

- Stage, preview impacts, and enforce policy (오픈소스 3.33) (3.3) — https://docs.tigera.io/calico/latest/network-policy/staged-network-policies
- Use external IPs or networks rules in policy (오픈소스 3.33) (3.3) — https://docs.tigera.io/calico/latest/network-policy/policy-rules/external-ips-policy
- DNS policy (Calico Enterprise 3.23) (3.3) — https://docs.tigera.io/calico-enterprise/latest/network-policy/domain-based-policy
- eBPF use cases (오픈소스 3.33) — 표준 데이터 플레인은 iptables (3장 표) — https://docs.tigera.io/calico/latest/operations/ebpf/use-cases-ebpf

**취약점**

- CVE-2023-27595 — Cilium 1.13.0, 에이전트 시작 직후 정책 우회, 1.13.1에서 수정 (3.4, 5.3) — https://github.com/cilium/cilium/security/advisories/GHSA-r5x6-w42p-jhpp

**법규·인증기준**

- 신용정보의 이용 및 보호에 관한 법률 (법률 제21445호, 2026.9.11 시행) — 제2조제7호·제13호, 제15조제1항, 제19조제1항 (1.5)
- 신용정보의 이용 및 보호에 관한 법률 시행령 (대통령령 제36671호, 2026.9.11 시행) — 제16조제1항제1호 (1.5, 5.5)
- 클라우드컴퓨팅 발전 및 이용자 보호에 관한 법률 (법률 제21066호, 2025.10.1 시행) — 제23조제2항 (1.5)
- 클라우드컴퓨팅 발전 및 이용자 보호에 관한 법률 시행령 (대통령령 제35947호, 2026.1.2 시행) — 제3조 (1.5)
- 한국인터넷진흥원, 정보보호 및 개인정보보호 관리체계 인증기준 안내서 (2023.11) — 2.6.1, 2.6.7, 2.9.1, 2.9.4, 2.9.5, 2.11.3 (5.5)
- 한국인터넷진흥원, ISMS-P 인증제도 안내서 (2024.7) (5.5)

**설계 원칙**

- J. H. Saltzer, M. D. Schroeder, "The Protection of Information in Computer Systems," *Proceedings of the IEEE*, 63(9), 1975 (2.1) — https://web.mit.edu/Saltzer/www/publications/protection/Basic.html
- 과학기술정보통신부·한국인터넷진흥원·한국제로트러스트포럼, 「제로트러스트 가이드라인 2.0」 (2024.12) — 정책결정지점(PDP)·정책시행지점(PEP) 용어 (1.4, 2.1)

**실습 도구**

- Nmap Network Scanning, 5장 "TCP SYN (Stealth) Scan" Table 5.2 — SYN 스캔 응답별 포트 상태 (4.1) — https://nmap.org/book/synscan.html
- kind v0.24.0 릴리스 노트 — kube-network-policies로 NetworkPolicy 기본 지원 (README) — https://github.com/kubernetes-sigs/kind/releases/tag/v0.24.0

**직접 구현 [실무 경험]**

- secure-enroll-demo — https://github.com/loquemedalagana/secure-enroll-demo (1.4)
