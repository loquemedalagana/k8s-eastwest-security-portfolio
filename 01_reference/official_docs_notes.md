# 공식 문서 인용 원문 — 설계 근거 모음 (2026-11-03 확인)

> 본문(03_writing/)의 기술 주장을 검증하기 위해 직접 확인한 공식 문서 원문과 버전을 정리한 참고 자료다.
> 웹 문서는 11/3에 직접 열어 확인한 문장만 적었다. `stable` 주소는 새 버전이 나오면 내용이 바뀔 수 있으므로 확인 버전을 함께 적는다.
> 판정: ✅ 본문과 일치 / ⚠️ 본문 수정 필요 / ❓ 원문 미확보(2차 자료 또는 미확인)

---

## 1. Cilium 공식 문서 (docs.cilium.io, 11/3 stable = 1.20.4, 실습은 1.20.1)

### 1-1. Introduction to Cilium & Hubble ✅
- URL: https://docs.cilium.io/en/stable/overview/intro/
- 원문: "It is built on top of Cilium and eBPF to enable deep visibility into the communication and behavior of services"
- 본문: 2.1, 3.2

### 1-2. Component Overview ✅
- URL: https://docs.cilium.io/en/stable/overview/component-overview/
- 원문:
  - Hubble 서버: "embedded into the Cilium agent in order to achieve high performance and low-overhead"
  - Relay: "Relay (`hubble-relay`) is a standalone component"
  - 에이전트: "manages the eBPF programs which the Linux kernel uses to control all network access in / out of those containers"
  - 커널 기능: "Cilium is capable of probing the Linux kernel for available features"
  - UI: "The graphical user interface (`hubble-ui`) utilizes relay-based visibility to provide a graphical service dependency and connectivity map." (11/3 cilium 저장소 v1.20.4 원본 Documentation/overview/component-overview.rst에서 직접 확인)
- 본문: 2.1, 3장 머리 표, 3.2(64행), 3.4(106·108행)

### 1-3. Policy Enforcement (Overview of Network Security) ✅
- URL: https://docs.cilium.io/en/stable/security/network/policyenforcement/
- 주의: 이름이 비슷한 "Policy Enforcement Modes"(security/policy/intro/)와 다른 페이지다
- 원문:
  - "All security policies are described assuming stateful policy enforcement for session based protocols."
  - "If the policy allows `A => B` then reply packets from `B` to `A` are automatically allowed as well."
  - "However, `B` is not automatically allowed to initiate connections to `A`."
- 본문: 2.4 (2) 243행, 3장 머리 표
- 실습 근거: `20261030_04_final_forwarded_tcp.txt` 39~49행 — `policy-verdict`는 SYN에만, 이후 FORWARDED

### 1-4. Identity-Based ✅ (부록 E에 없음 → 추가 필요)
- URL: https://docs.cilium.io/en/stable/security/network/identity/
- 원문:
  - "security is based on the identity of a pod, which is derived through labels"
  - Cilium "entirely separates security from network addressing"
  - "This identity can be shared between pods."
- 본문: 3.2 51행 "같은 라벨 조합의 워크로드에 보안 ID를 부여하고, 정책을 IP가 아니라 이 ID로 집행한다(Cilium 공식 문서)"
- 실습 근거: `20261030_03_deny_only_hubble.txt` — CoreDNS 파드 2개(4hvnc, lsc95)가 모두 `ID:948`

### 1-5. Creating Policies from Verdicts (Policy Audit Mode) ⚠️
- URL: https://docs.cilium.io/en/stable/security/policy-creation/
- 원문:
  - "allow all traffic while logging all connections that would otherwise be dropped by network policies"
  - "When Policy Audit Mode is enabled, no network policy is enforced"
  - "this setting is not recommended for production deployment"
  - 데몬 전체: `--policy-audit-mode=true`, ConfigMap `policy-audit-mode: "true"` 뒤 `rollout restart ds/cilium`, Helm `policyAuditMode=true`
  - **엔드포인트 단위**: "Cilium can enable Policy Audit Mode for a specific endpoint" — `cilium-dbg endpoint config "$ENDPOINT" PolicyAuditMode=Enabled`
  - "This approach is meant to be temporary." / "Restarting Cilium pod will reset the Policy Audit Mode to match the daemon's configuration."
- 본문: 2.2(71행) ✅, 3.2(62행) ✅, 3.3(76행) ✅ 엔드포인트 단위 언급
- **⚠️ 4.4(115행)·5.1(17행) "네임스페이스 하나만 관찰할 수 없다"는 원문과 어긋남** — 엔드포인트 단위가 있으나 재시작 시 초기화되는 임시 설정
- 실습 근거: README 2단계 — ConfigMap 패치 + `rollout restart`로 데몬 전체에 적용

### 1-6. DNS 기반 정책 (FQDN egress) ✅
- URL (튜토리얼): https://docs.cilium.io/en/stable/security/dns/ — "Locking Down External Access with DNS-Based Policies"
  - "By default, Cilium uses an in-agent DNS proxy for DNS policy enforcement."
  - "`rules: dns` instructs Cilium to inspect and allow DNS lookups matching specified patterns."
  - matchName: "The destination DNS should match exactly the name specified in the rule."
- URL (정책 언어): https://docs.cilium.io/en/stable/security/policy/layer3/#dns-based
  - "In order to associate domain names with IP addresses, Cilium intercepts DNS responses per-Endpoint using a DNS Proxy."
  - "This requires Cilium to be configured with `--enable-l7-proxy=true` and an L7 policy allowing DNS requests…"
- 본문: 2.3(164행 "DNS 응답을 봐야 하므로 dns 규칙을 함께 건다" — **layer3 페이지가 근거**), 3.2(66·70행)
- 실습 근거: `20261030_05_fqdn.txt` — example.com OK, 1.1.1.1 BLOCKED, `to-proxy FORWARDED` → `dns-request proxy FORWARDED`

### 1-7. Kubernetes without kube-proxy (socket-LB) ✅
- URL: https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/#socket-loadbalancer-bypass-in-pod-namespace
- 원문 (요지·발췌):
  - socket-LB는 `connect`·`sendmsg`·`recvmsg`에서 "the destination IP is checked for an existing service IP and one of the service backends is selected as a target"
  - "the corresponding kernel socket is actually connected to the backend address"
  - 서비스 IP를 파드 안에서 보이게 하는 옵션: "Setting `socketLB.hostNamespaceOnly=true` enables this bypassing mode."
- 본문: 2.4 (3) 251행, 3장 머리 표, 3.4(112행)
- 주의: "파드 안에서 서비스 IP가 보이지 않는다"는 **기본 설정** 기준. 우회 옵션을 켜면 보인다
- 실습 근거: `20261030_03_deny_only_packet.txt` 목적지 `10.244.0.202:53` = `20261030_03_coredns_ip.txt`의 coredns-lsc95

### 1-8. Upgrade Guide — Upgrade Impact ✅
- URL: https://docs.cilium.io/en/stable/operations/upgrade/#upgrade-impact
- 원문:
  - 네트워킹·정책 집행·로드밸런싱은 "will remain functional in general"
  - "Existing policy will remain effective but implementation of new policy rules will be postponed to after the upgrade has been completed on a particular node."
  - L7: "API-aware policy rules are enforced in user space proxies and are running as part of the Cilium pod." / "Upgrading Cilium causes the proxy to restart, which results in a connectivity outage and causes the connection to reset."
  - 모니터링: "Events are queued up and read after the upgrade." / "If the number of events exceeds the event buffer size, events will be lost."
- 사전 점검: "Running pre-flight check (Required)" — https://docs.cilium.io/en/stable/operations/upgrade/#running-pre-flight-check-required
- 본문: 0장 판단 1, 1.6 표(L7), 2.1(35행), 3.2(68행 L7 리셋), 3.4(107행), 5.3(88행, pre-flight)
- 실습 근거(관련): `20261030_06_relay_baseline.txt` ↔ `_relay_zero.txt` 매트릭스 동일 — 에이전트 재시작이 아니라 Relay 0개 실험임에 유의

### 1-9. Configuring Hubble exporter ✅
- URL: https://docs.cilium.io/en/stable/observability/hubble/configuration/export/
- 원문: "Hubble Exporter is a feature of cilium-agent that lets you write Hubble flows to a file for later consumption as logs."
- 본문: 2.1, 3.4, 4.1, 5.1, 5.3 (모두 [제안], 미구현)

### 1-10. Command reference — cilium-agent ✅
- URL: https://docs.cilium.io/en/stable/cmdref/cilium-agent/
- 원문: `--allow-localhost string   Policy when to allow local stack to reach local endpoints { auto | always | policy } (default "auto")`
- 본문: 4.2(그림 6), 4.4(133행 "공식 문서는 플래그와 기본값만 밝힌다"), 5.1(29행)
- 실습 근거: `20261101_09_platform_probe.txt` — Ready True, `(host) -> demo/frontend:80 policy-verdict:L3-Only INGRESS ALLOWED`

### 1-11. IPsec Transparent Encryption ⚠️ (per-tunnel keys 근거 위치)
- URL: https://docs.cilium.io/en/stable/security/network/encryption-ipsec/
- 원문 (1.20.4):
  - 같은 노드: "Packets are not encrypted when they are destined to the same node from which they were sent."
  - 키 배포: "This guide uses Kubernetes secrets to distribute keys." (Secret `cilium-ipsec-keys`)
  - 성능: "Decryption with Cilium IPsec is limited to a single CPU core per IPsec tunnel." (#limitations)
- **per-tunnel keys**: 1.20.4 stable 페이지에는 해당 문장이 없다(11/3 확인). 같은 문서의 **v1.16 원본**(Documentation/security/network/encryption-ipsec.rst @ v1.16.2)에 있다:
  - "The `+` sign in the secret is mandatory since v1.16."
  - "It will force the use of per-tunnel IPsec keys."
  - 확인 경로: Cilium 공식 저장소 https://github.com/cilium/cilium/blob/v1.16.2/Documentation/security/network/encryption-ipsec.rst (52~53행)
- 본문: 3.3(90·91행, 그림 8 캡션 97행), 4.4(129행)
- 실습 근거: README 14-0 `keys="3+ rfc4106(...)"`, `20261103_14_ipsec_setup.txt` SA `spi 0x00000003`, `replay_window`

### 1-12. CVE-2023-27595 ✅
- URL: https://github.com/cilium/cilium/security/advisories/GHSA-r5x6-w42p-jhpp
- 요지: 1.13.0에서 Cilium 시작 직후 짧은 구간 동안 eBPF 프로그램이 붙지 않아 정책이 집행되지 않음 → 새 연결 장애 또는 Network Policy 우회. 1.12.x 이하 영향 없음. 1.13.1 이상에서 수정, 우회책 없음
- 본문: 3.4(107행), 5.3(88행)

---

## 2. 쿠버네티스 공식 문서 ✅

### 2-1. Network Policies
- URL: https://kubernetes.io/docs/concepts/services-networking/network-policies/
- 확인 경로: kubernetes/website 저장소 원본 `content/en/docs/concepts/services-networking/network-policies.md` (웹 페이지는 길이 때문에 자동 확인이 잘림)
- 원문:
  - "A pod is isolated for egress if there is any NetworkPolicy that both selects the pod and has "Egress" in its policyTypes"
  - "Network policies do not conflict; they are additive"
  - "both the egress policy on the source pod and the ingress policy on the destination pod need to allow the connection"
  - "Network policies are implemented by the network plugin."
  - "By default, a pod is non-isolated for egress; all outbound connections are allowed."
  - "Thus, order of evaluation does not affect the policy result."
  - "What you can't do with network policies" 목록: "The ability to log network security events (for example connections that are blocked or accepted)." / "The ability to explicitly deny policies (currently the model for NetworkPolicies are deny by default, with only the ability to add allow rules)."
  - 위 네 줄은 11/3 kubernetes/website 저장소 원본(main)에서 직접 확인
- 본문: 2.3 정의 상자(83행 출처), 3장 머리 표, 4.3, 5.1

---

## 3. Calico (docs.tigera.io) — 실습하지 않음 ✅

### 3-1. Stage, preview impacts, and enforce policy (Calico Open Source 3.33)
- URL: https://docs.tigera.io/calico/latest/network-policy/staged-network-policies
- 원문: "You can also preview the impacts of a staged policy on existing traffic." / 영향은 "reflected in the `policies.pending` field of the generated flow logs" / "the Calico Whisker web console"
- 본문: 3.3(76행), 3장 비교표

### 3-2. Use external IPs or networks rules in policy (Calico Open Source 3.33)
- URL: https://docs.tigera.io/calico/latest/network-policy/policy-rules/external-ips-policy
- 원문: "Using Calico network policy, you can define IP addresses/CIDRs directly in policy to limit traffic to external networks." (도메인 이름 언급 없음)
- 본문: 3.3(78행)

### 3-3. DNS policy (Calico Enterprise 3.23)
- URL: https://docs.tigera.io/calico-enterprise/latest/network-policy/domain-based-policy
- 원문: "Using domain names in policy rules is limited to only egress allow rules."
- 본문: 3.3(78행) "도메인 이름 기반 정책(DNS policy)은 상용판 문서에만 있다"
- 주의: 부록 E는 이 문서를 "Egress access controls"로 적었다. 확인한 페이지 제목은 "DNS policy"

### 3-4. eBPF use cases (Calico Open Source 3.33)
- URL: https://docs.tigera.io/calico/latest/operations/ebpf/use-cases-ebpf
- 원문: "Calico offers an eBPF data plane as an alternative to our standard Linux data plane (which is iptables based)."
- 본문: 3장 머리 표("About Calico eBPF"로 표기), 3.4 출처
- 주의: 부록 E에 없음

---

## 3-5. 실습 도구 ✅

### Nmap Network Scanning — 5장 TCP SYN (Stealth) Scan, Table 5.2
- URL: https://nmap.org/book/synscan.html
- 원문(요지): SYN/ACK 응답 → open, RST 응답 → closed, 재전송 뒤에도 응답 없음 → filtered (특정 ICMP unreachable 오류도 filtered)
- 본문: 4.1(25행)
- 실습 근거: `20261101_13-2_portscan_nopolicy.txt`(open/closed), `20261101_13-1_portscan_deny.txt`(전부 filtered)

### kind v0.24.0 릴리스 노트
- URL: https://github.com/kubernetes-sigs/kind/releases/tag/v0.24.0
- 원문: "Out-of-the-box support for network policy via sigs.k8s.io/kube-network-policies"
- 본문: README 용어 설명(CNI)

## 4. 설계 원칙 ✅

### 4-1. Saltzer & Schroeder, "The Protection of Information in Computer Systems" (1975)
- URL: https://web.mit.edu/Saltzer/www/publications/protection/Basic.html
- 원문:
  - Economy of mechanism: 원치 않는 접근 경로는 "will not be noticed during normal use" → "line-by-line inspection of software" 같은 기법이 필요
  - Fail-safe defaults: "A design or implementation mistake in a mechanism that gives explicit permission tends to fail by refusing permission" … "since it will be quickly detected" / 반대로 "a design or implementation mistake in a mechanism that explicitly excludes access tends to fail by allowing access" … "may go unnoticed in normal use"
  - Complete mediation: "Every access to every object must be checked for authority." / "If a change in authority occurs, such remembered results must be systematically updated."
  - Least privilege: "Every program and every user of the system should operate using the least set of privileges necessary to complete the job."
  - Compromise recording: "It is sometimes suggested that mechanisms that reliably record …" / "this approach is used rarely"
- 본문: 2.1 원칙 표(44~56행)

### 4-2. 제로트러스트 가이드라인 2.0 ✅ — 프로젝트 문서 `241203_제로트러스트_가이드라인_2.0.pdf`
- 발간: 표지 "한국제로트러스트포럼 2024. 12." / 서문 "본 가이드라인 2.0의 발간을 위하여 과학기술정보통신부와 한국인터넷진흥원 및 한국제로트러스트포럼 정책·제도분과 소속 산학연관 전문가들을 중심으로 2024년 5월 제로트러스트 가이드라인 연구반을 구성하였다."
- 부록 용어 정의 (p.184): "정책결정지점 (PDP, Policy Decision Point) ‣ 접근 주체가 리소스에 접근할 수 있는지를 최종적으로 결정하여 이를 정책시행지점(PEP)에게 명령하는 논리적 개체로, 정책 엔진(PE)과 정책 관리자(PA)로 구성"
- 부록 용어 정의 (p.185): "정책시행지점 (PEP, Policy Enforcement Point) ‣ 접근 주체와 리소스 사이를 연결하고 모니터링하며 최종적으로 연결을 종료하는 논리적 개체로, PDP의 정책 관리자에게 접근 요청을 전달하고 접근 승인 여부를 전달받아 현재 접근 세션에 직접 반영"
- 같은 표기: 그림 2-2(p.25), 참고 "제로트러스트 아키텍처 보안 모델의 논리 구성 요소"(p.26), 표 2-2(p.27)
- 표 2-1 나.(p.24): "정책을 실행하는 지점(PDP 및 PEP 혹은 일부 기능)은 분산되어 있을 수 있으나, 가급적이면 중앙집중적인 정책 관리에 의한 접근 여부 결정이 필요"
- NIST 언급(p.22): "NIST SP 800-207에서는 제로트러스트 관점에서의 접근에 대해 [그림 2-1]과 같은 개념 모델을 제시한 바 있다." / 바로 앞: "최종적인 접근 결정 및 시행에 대한 역할은 정책결정지점(PDP) 및 정책시행지점(PEP)이 맡게 된다."
- 쪽수는 책자 인쇄 쪽수(텍스트 추출본의 쪽 머리말 기준)
- 본문 표기와 비교: 본문 1.4·2.1은 "정책 집행 지점(PEP)", secure-enroll-demo README는 "정책 시행 지점(PEP)"

---

## 5. 법규·인증기준 ✅ (로컬 파일 대조)

### 5-1. 전자금융감독규정 (금융위원회고시 제2026-29호, 2026.7.15 시행) — 프로젝트 파일 PDF
- 제14조의2 제7항: "제1항의 절차를 거친 클라우드컴퓨팅서비스 제공자의 정보처리시스템이 위치한 전산실에 대해서는 제11조제1호 및 제2호, 제15조제1항제5호를 적용하지 아니한다. 다만, …고유식별정보 또는 개인신용정보를 클라우드컴퓨팅서비스를 통하여 처리하는 경우에는 제11조제2호를 적용하고, 해당 정보처리시스템을 국내에 설치하여야 한다."
- 제14조의2 제1항: 1. 이용업무의 중요도 평가 / 2. 클라우드컴퓨팅서비스 제공자의 건전성 및 안전성 등에 대한 평가 / 3. 업무 연속성 계획 및 안전성 확보조치의 수립ㆍ시행
- 제15조제1항제1호: "해킹 등 전자적 침해행위로 인한 사고를 방지하기 위한 정보보호시스템 설치 및 운영"
- 제15조제1항제3호: "내부통신망과 연결된 내부 업무용시스템은 인터넷(무선통신망 포함) 등 외부통신망과 분리ㆍ차단 및 접속 금지." 단서 가목(연구ㆍ개발 목적 + 망분리 대체 정보보호통제 + 정보보호위원회 승인), 나목("금융감독원장의 확인을 받은 경우"). 호 개정 표시 `<개정 2013. 12. 3., 2022. 11. 23.>`
- 제15조제1항제5호: "전산실 내에 위치한 정보처리시스템과 해당 정보처리시스템의 운영, 개발, 보안 목적으로 직접 접속하는 단말기에 대해서는 인터넷 등 외부통신망으로부터 물리적으로 분리할 것." 단서 가목(같음), 나목("금융감독원장이 인정하는 경우"). `<신설 2013. 12. 3., 개정 2015. 2. 3., 2022. 11. 23.>`
- 제15조제2항: "제1항제1호의 규정에 따른 정보보호시스템의 안전한 운영을 위하여 금융감독원장이 정하는 사항을 준수하여야 한다.<개정 2025. 2. 5.>"
- 제15조제3항: "제1항 각 호의 정보보호시스템에 대하여 책임자를 지정ㆍ운영하여야 하며, 운영결과는 1년 이상 보존하여야 한다."
- 제15조제4항: "해킹 등 전자적 침해의 예방, 피해 최소화 및 신속한 복구를 위한 대책을 수립ㆍ운용하여야 한다."
- 제18조(IP주소 관리대책): "…내부 IP주소 및 외부 IP주소의 인터넷 접속내용을 1년 이상 별도로 기록ㆍ보관하여야 한다."
- 본문: 1.5(114·118행), 5.4(110행), 5.5(139~164행)

### 5-2. 정보보호 및 개인정보보호 관리체계 인증기준 안내서 (2023.11) — 프로젝트 문서
- 2.6.1 네트워크 접근 (p.101): "분리된 네트워크 영역 간에는 침입차단시스템, 네트워크 장비 ACL 등을 활용하여 네트워크 영역 간 업무수행에 필요한 서비스의 접근만 허용하도록 통제"
- 2.6.7 인터넷 접속 통제 (p.115): "…주요 정보시스템, 주요 직무 수행 및 개인정보 취급 단말기 등에 대한 인터넷 접속 또는 서비스 (P2P, 웹하드, 메신저 등)를 제한하는 등 인터넷 접속 통제 정책을 수립·이행하여야 한다."
- 2.9.1 변경관리 (p.133): "(방화벽 등 보안시스템 정책 변경 필요성, 정책 변경 시 문제점 및 영향도 등)" / "변경 실패에 따른 복구방안을 사전에 고려"
- 2.9.4 로그 및 접속기록 관리 (p.139): "네트워크 이벤트 로그 : IP주소 할당, 주요 구간 트래픽 로그" / "보안시스템 로그 : 관리자 접속, 보안정책(룰셋) 등록·변경·삭제 등". 관련 법규: 개인정보 보호법 제29조, 개인정보의 안전성 확보조치 기준 제8조
- 2.9.5 로그 및 접속기록 점검 (p.143): "로그 검토 주기, 대상, 방법 등을 포함한 로그 검토 및 모니터링 절차". 관련 법규: 개인정보 보호법 제29조, 안전성 확보조치 기준 제8조
- 2.11.3 이상행위 분석 및 모니터링 (p.175): "네트워크 트래픽, 데이터 흐름, 이벤트 로그 등을 수집하여 분석 및 모니터링" / "기준 및 임계치를 정의"
- 쪽수는 텍스트 추출본 기준(책자 인쇄 쪽수)
- 본문: 5.4(110행), 5.5(139~166행)

### 5-3. ISMS-P 인증제도 안내서 (2024.7) — 프로젝트 파일 PDF ⚠️
- 인증범위 기준 (PDF 35쪽): "ISMS 의무인증범위 내에 있는 서비스, 자산, 조직(인력)을 보호하기 위한 보안시스템은 인증범위에 모두 포함한다."
- 범위 표 "내부용 네트워크 및 보안 시스템" (PDF 43·47쪽): 보안시스템 예시 "DRM, DLP, 백신, PC보안, PMS(패치관리시스템), 보안USB 등" / "※ S/W형태의 보안솔루션인 경우, 관리용 서버 포함"
- 본문: 5.5(160행) "소프트웨어 형태의 보안 솔루션도 인증범위의 보안시스템에 포함한다"
- **⚠️ 원문은 '인증범위를 보호하는 보안시스템은 모두 포함', 'S/W형 보안솔루션은 관리용 서버까지 포함'이다.** 본문 표현은 두 문장을 합쳐 일반화한 것이라 원문 그대로의 문장으로 바꾸는 게 안전하다

### 5-4. ISO/IEC 27001:2022 부속서 A (Annex A) ❓ — 원문 미확보, 2차 자료 (2027-01-01 확인)
- 표준: ISO/IEC 27001:2022 (유료 표준, https://www.iso.org/standard/27001). 부속서 A의 통제 번호는 ISO/IEC 27002:2022의 5~8절 번호와 같다
- 확인한 것 (통제 번호와 영문 제목만): 8.15 Logging / 8.16 Monitoring activities / 8.20 Networks security / 8.22 Segregation of networks / 8.23 Web filtering / 8.32 Change management
- 확인 경로: ISMS.online의 ISO 27002:2022 통제 해설 페이지. 벤더 해설 자료이며 표준 원문 대조가 아니다
  - https://www.isms.online/iso-27002/control-8-15-logging/
  - https://www.isms.online/iso-27002/control-8-16-monitoring-activities/
  - https://www.isms.online/iso-27002/control-8-32-change-management/
  - 8.20·8.22·8.23 제목은 위 페이지의 통제 목록과 같은 사이트의 해당 통제 페이지 제목으로 확인
- 확인하지 못한 것:
  - 통제문 원문 — ISO 온라인 미리보기(iso.org/obp)는 자동 조회가 막혀(403) 열지 못했다
  - 국문 제목 (KS X ISO/IEC 27001)
  - ISMS-P와 ISO/IEC 27001의 공식 대응표 — 찾지 못했다. `compliance_mapping.md` 2절의 연결은 두 기준의 요구사항 내용을 비교해 직접 정리한 것이다
- 사용처: `compliance_mapping.md` 2절. 본문(03_writing/)에는 ISO 인용이 없다

---

## 6. 직접 구현 — secure-enroll-demo ✅ (11/3 로컬 저장소 대조)

- 공개 저장소: https://github.com/loquemedalagana/secure-enroll-demo (기본 브랜치 main)
- 1.4가 인용한 네 경로는 origin/main에 모두 있다: `lib/policy.ts`, `tests/matrix.test.mjs`, `.github/scripts/audit-gate.mjs`, `docs/zero-trust-mapping.md` (+ `.github/audit-exceptions.json`)
- 1.4 주장 대조:
  - 인가 결정 한 곳: `lib/policy.ts`의 `export function can(user, action, resource)` ✅
  - 집행은 진입점마다: `can()` 호출 4곳 — `app/enrollments/page.tsx`, `app/admin/page.tsx`, `app/api/enrollments/[id]/route.ts`, `app/api/admin/enrollments/route.ts` ✅
  - 허용·거부 쌍 테스트: `tests/matrix.test.mjs` — 예: "student → 관리자 API 403", "admin → 관리자 API 200", "student → 타인 신청 403" ✅
  - 예외 목록: `.github/audit-exceptions.json` — 항목마다 `id`(GHSA), `reason`, `expires` ✅
  - 감사 게이트: `audit-gate.mjs` 주석 "실패 조건: (1) 예외 목록에 없는 high 이상 권고 (2) 만료된 예외 (3) audit 실행·파싱 실패(fail-closed)" ✅
  - 거부 페이지 200 한계: README 88행 "관리자 페이지(`/admin`)는 권한이 없을 때 "403 접근 권한 없음" 안내 화면을 HTTP 200으로 보여줍니다." ✅
  - PDP/PEP 틀: `docs/zero-trust-mapping.md` 제목 "제로 트러스트 매핑: PDP/PEP로 읽는 접근통제 구조" ✅
- **용어 주의**: 공개된 origin/main의 zero-trust-mapping.md는 "PEP: 집행", README는 "정책 시행 지점". 본문 1.4·2.1은 "정책 집행 지점"

## 7. 원문 미확보 ❓

| 항목 | 본문 위치 | 현재 근거 | 할 일 |
|---|---|---|---|
| 2026.1.20 금융위·금감원 개정안(제15조①3호 SaaS 예외, 사전예고 2026.1.20~2.9) | 1.5 116행 | 2차 자료: 김·장 법률사무소 뉴스레터, 법률신문, 아시아경제(2026.1) — 원문 추가 확인 필요| 금융위원회 규정변경예고 원문 또는 보도자료 저장 |
| 2025.2 개정 전 제15조제2항 각 호(보안정책 변경 이력 요건) | 5.4 110행, 5.5 160행 | 현행 PDF에 `<개정 2025. 2. 5.>` 표시만 있음 | 국가법령정보센터 연혁에서 2025.2.5 이전 조문 저장 |
| 제15조①3호·5호 가목의 "2022.11 신설" | 1.5 114행 | 현행 PDF는 호 단위로 "개정 2022. 11. 23." 표시. 가목 자체의 신설 여부는 연혁 확인 필요 | 연혁 확인 전까지 "(가목)" 또는 "2022.11 개정"으로 |
| ISO/IEC 27001:2022 Annex A 통제문 원문, 국문 제목 | 본문 인용 없음 (`compliance_mapping.md` 2절) | 2차 자료: ISMS.online 통제 해설 — 번호와 영문 제목만 확인 (5-4) | 표준 원문(ISO 또는 KS X ISO/IEC 27001)을 확보해 통제문·제목 대조 |
