# sec-k8s-lab — East-West 마이크로 세그멘테이션 최소 실습

kind 단일 노드 + Cilium + Hubble 위에 서비스 4개를 올리고,
**관찰(Audit) → default-deny → DNS 허용 → 명시 허용 → egress** 순서로 정책을 걸면서
연결 매트릭스와 Hubble 플로우로 허용·차단을 둘 다 확인한다. 마지막으로 Hubble Relay를 꺼도 집행이 그대로인지 본다.

다시 실행할 명령은 이 파일에만 둔다. 단계마다 새 터미널에서 실행하고, 출력은 `tee`로 `evidence/`에 저장한다.

0~6단계는 정책을 단계적으로 걸며 허용·차단이 의도대로인지 확인한다. 8~13-2단계는 운영 관점을 확인한다 — 차단 기록 전수(8), 플랫폼 트래픽(9), 롤백 세 가지(10), FQDN 정책 삭제 후 복귀(11), ICMP(12), 서비스 NAT 의 위치(13), 침해를 가정한 포트 스캔 전후 비교(13-1·13-2). 14단계는 별도 2노드 클러스터에서 IPsec 을 켜고, 암호화가 정책 판정을 바꾸지 않는지 본다. 14-4 는 같은 노드의 다른 파드도 같은 SA 로 암호화되는지 본다(11/3 추가).

## 구조
```
frontend ──▶ auth
frontend ──▶ api ──▶ worker
```
| 파일 | 역할 |
|---|---|
| `kind-config.yaml` | 기본 CNI 끈 단일 노드 클러스터 |
| `kind-config-ipsec.yaml` | 14단계(IPsec 확인) 전용 2노드 클러스터 `sec-ipsec` |
| `setup.sh` | 클러스터 + Cilium/Hubble + 샘플 서비스 한 번에 |
| `manifests/00,10` | 네임스페이스, 서비스 4개 (nginx:alpine) |
| `manifests/20` | default-deny (Ingress+Egress) |
| `manifests/30` | DNS 허용 |
| `manifests/40` | 서비스 간 명시 허용 (S1 통제) |
| `manifests/50` | FQDN egress 허용 예시, CiliumNetworkPolicy (S2) |
| `tests/matrix.sh` | 12 경로 + egress + dns 매트릭스 |
| `tests/hubble-capture.sh` | verdict 별 플로우 캡처 (매트릭스 뒤 최근 40건) |
| `tests/99-tmp-allow-worker-api.yaml` | 10a 단계 롤백 확인용 임시 정책 2장 (운영 정책이 아님) |
| `tests/ipsec-samesa.sh` | 14-4 단계 — 같은 노드의 다른 파드도 같은 SA 로 암호화되는지 (SAD·SPD·SA 카운터·캡처·Hubble, 키 미출력·덮어쓰기 방지) |
| `evidence/` | 출력 저장. 파일명 `YYYYMMDD_NN_설명.txt` |

## 사전 준비 (한 번)
```bash
brew install kind cilium-cli hubble     # kubectl, docker 는 이미 있음
docker info >/dev/null                  # Docker Desktop 실행 중인지
```

## 다시 해 볼 때
- 모든 블록은 `02_lab/` 에서 실행한다 (ZIP 을 푼 폴더에서 `cd 02_lab`).
- evidence 파일명은 **실행한 날짜**로 정해진다. 같은 날 다시 실행하면 같은 이름이라 **덮어쓴다**(자정을 넘겨 실행한 14단계 파일은 `20261103_`으로 시작한다). 복습용으로 돌릴 때는 `tee evidence/...` 를 `tee /tmp/...` 로 바꾼다. 실수로 덮어썼다면 `git checkout 02_lab/evidence/<파일>`로 커밋된 원본을 되돌린다. 본문이 인용하는 evidence는 모두 커밋된 원본이다.
- 처음부터: `./teardown.sh` → 0단계 → 1단계 …

## Hubble 조회 터미널 (1단계부터 계속 켜 둔다)
별도 터미널 하나에서 실행하고 닫지 않는다. `hubble observe`·`hubble-capture.sh` 는 이 연결(4245 포트)을 쓴다.
```bash
cilium hubble port-forward
```
cilium 재시작(2·3단계)이나 Relay 0개(6단계) 뒤에 끊기면 같은 명령을 다시 실행한다.

## 실행 순서

### 0. 클러스터 생성 + 상태 스냅샷
```bash
./setup.sh 2>&1 | tee /tmp/sec_setup.log      # 3~10분. 설치 중 Pending·Init·"1 errors" 는 정상 과정
{ echo "# setup 결과  $(date '+%Y-%m-%d %H:%M:%S')"
  echo '## versions'; kind version; cilium version 2>&1; hubble version; kubectl version 2>&1
  echo; echo '## cilium status'; cilium status 2>&1
  echo; echo '## nodes'; kubectl get nodes -o wide
  echo; echo '## demo pods'; kubectl -n demo get pods -o wide --show-labels
} 2>&1 | tee evidence/$(date +%Y%m%d)_00_setup_status.txt
```
기대: `cilium status` 에서 Cilium·Operator·Envoy·Hubble Relay 모두 OK, demo 파드 4개 Running.

### 1. 정책 없음 — 전부 열려 있음을 기록 (S1: 기본값은 전부 허용)
```bash
hubble status                                   # Healthcheck: Ok 여야 2단계부터 Hubble 캡처가 된다
./tests/matrix.sh | tee evidence/$(date +%Y%m%d)_01_no_policy.txt
```
기대: 12 경로 전부 OK, egress 전부 OK. `*` 가 9개 이상 찍힌다 (최종 기대값과 다르므로).

### 2. 관찰(Policy Audit Mode) — 막지 않고 "무엇이 막힐지"만 본다
```bash
# Audit Mode 켜기 (데몬 전체)
kubectl -n kube-system patch configmap cilium-config --type merge -p '{"data":{"policy-audit-mode":"true"}}'
kubectl -n kube-system rollout restart ds/cilium && kubectl -n kube-system rollout status ds/cilium
sleep 20; hubble status                 # 실패하면 Hubble 조회 터미널의 port-forward 를 다시 켠다

# 정책을 전부 적용해도 Audit Mode 라 차단되지 않는다
kubectl apply -f manifests/20-default-deny.yaml -f manifests/30-allow-dns.yaml -f manifests/40-allow-flows.yaml

./tests/matrix.sh | tee evidence/$(date +%Y%m%d)_02_audit_matrix.txt      # 전부 OK 여야 함 (집행 안 됨)
./tests/hubble-capture.sh AUDIT | tee evidence/$(date +%Y%m%d)_02_audit_hubble.txt
```
기대: 매트릭스는 전부 OK, Hubble 에는 `policy-verdict:none AUDITED` 가 찍힌다 — "집행했다면 막혔을 것".
이 AUDITED 목록이 허용 목록을 검증하는 근거다. 여기에 정상 통신이 들어 있으면 40번 정책을 고친다.

### 3. default-deny 만 집행 — 의도된 오차단 재현 (DNS 포함 전부 끊김)
```bash
# Audit Mode 끄기
kubectl -n kube-system patch configmap cilium-config --type merge -p '{"data":{"policy-audit-mode":"false"}}'
kubectl -n kube-system rollout restart ds/cilium && kubectl -n kube-system rollout status ds/cilium
sleep 20; hubble status

kubectl delete -f manifests/40-allow-flows.yaml -f manifests/30-allow-dns.yaml   # 20 만 남긴다
./tests/matrix.sh | tee evidence/$(date +%Y%m%d)_03_deny_only.txt
./tests/hubble-capture.sh DROPPED | tee evidence/$(date +%Y%m%d)_03_deny_only_hubble.txt
```
기대: 전부 BLOCKED, **dns 열도 BLOCKED**. 서비스 간 BLOCKED 는 L3/L4 차단이 아니라 DNS 오차단 때문이다 — matrix.sh 가 서비스 이름으로 요청하므로 이름 조회가 먼저 막혀 SYN 이 나가지 않는다. Hubble DROPPED 에 udp/53 과 외부 IP 만 있고 서비스 간 TCP 드롭이 없는 것으로 확인한다. 서비스 간 L3/L4 차단 증거는 4단계에서 나온다.
증거: `evidence/20261030_03_deny_only.txt`, `_03_deny_only_hubble.txt`

#### 3-1. 패킷 수준 증빙 1건 — "DNS 질의는 나가는데 응답이 없다"
Hubble DROPPED(플로우)에 더해 파드 안에서 본 패킷을 한 컷 남긴다. 텍스트 출력만 저장한다(pcap 파일은 남기지 않는다).
```bash
F=evidence/$(date +%Y%m%d)_03_deny_only_packet.txt
POD=$(kubectl -n demo get pod -l app=frontend -o name)
echo "# pod 안 tcpdump (udp 53, deny-only)  $(date '+%F %T')" > $F
# 임시 컨테이너(netshoot)를 frontend 파드에 붙여 30초간 캡처. netadmin 프로필 = tcpdump 에 필요한 권한
kubectl -n demo debug "$POD" --image=nicolaka/netshoot --profile=netadmin -c pcap -q \
  -- timeout 30 tcpdump -nn -l -i eth0 -c 10 udp port 53
sleep 10   # 첫 실행은 이미지 다운로드. pcap 컨테이너가 Running 인지 확인 후 진행
kubectl -n demo exec deploy/frontend -- nslookup kubernetes.default.svc.cluster.local   # 실패 예상
sleep 25; kubectl -n demo logs "$POD" -c pcap >> $F
echo "# 같은 시각 Hubble (udp/53 DROPPED)" >> $F
hubble observe --namespace demo --protocol udp --port 53 --verdict DROPPED --last 10 -o compact >> $F
cat $F
```
기대: 파드 eth0 에 A·AAAA 질의만 보이고 응답은 없다. 목적지는 kube-dns 서비스 IP(`10.96.0.10`)가 아니라 CoreDNS 파드 IP 다 — kube-proxy replacement 의 socket-LB 가 `connect` 시점에 서비스 IP 를 백엔드로 바꾸기 때문이다(공식 문서 kubeproxy-free "Socket LoadBalancer Bypass in Pod Namespace"). 같은 시각 Hubble 에 같은 출발 포트의 `Policy denied DROPPED (UDP)`.
첫 실행은 이미지 다운로드 때문에 캡처가 질의보다 먼저 끝날 수 있다. 그러면 이름을 바꿔(`-c pcap2`) 다시 캡처한다 — 임시 컨테이너는 파드가 다시 만들어질 때까지 남아 같은 이름을 다시 쓸 수 없다.
증거: `evidence/20261030_03_deny_only_packet.txt`, `_03_coredns_ip.txt`

### 4. DNS 허용 + 명시 허용 — 최종 상태
```bash
kubectl apply -f manifests/30-allow-dns.yaml
kubectl apply -f manifests/40-allow-flows.yaml
./tests/matrix.sh | tee evidence/$(date +%Y%m%d)_04_final.txt
./tests/hubble-capture.sh DROPPED   | tee evidence/$(date +%Y%m%d)_04_final_dropped.txt
./tests/hubble-capture.sh FORWARDED | tee evidence/$(date +%Y%m%d)_04_final_forwarded.txt
# 위 FORWARDED 캡처는 최근 40건이 DNS 플로우로 채워져 허용 TCP 가 안 보일 수 있다. TCP 만 넓게 본다:
./tests/matrix.sh >/dev/null; hubble observe --namespace demo --protocol tcp --verdict FORWARDED --last 1000 -o compact --print-node-name=false | tee evidence/$(date +%Y%m%d)_04_final_forwarded_tcp.txt
```
기대: `*` 가 0개. frontend→auth, frontend→api, api→worker 만 OK. worker 행 전부 BLOCKED (S1 차단). egress 전부 BLOCKED (S2 차단). dns 전부 OK. DROPPED 에 서비스 간 `TCP SYN … Policy denied DROPPED`. TCP FORWARDED 는 허용 3경로만 `EGRESS ALLOWED` → `INGRESS ALLOWED` → `to-endpoint FORWARDED`(SYN~FIN), 판정 줄은 첫 SYN 에만.
증거: `evidence/20261030_04_final.txt`, `_04_final_dropped.txt`, `_04_final_forwarded.txt`, `_04_final_forwarded_tcp.txt`

### 5. FQDN egress 1건 허용 — S2 의 "그래도 나가야 하는 것"
```bash
kubectl apply -f manifests/50-egress-fqdn-example.yaml; sleep 5
{ echo "# FQDN egress  $(date '+%F %T')"
  kubectl -n demo get ciliumnetworkpolicy
  echo "## api -> https://example.com (OK 기대)"
  kubectl -n demo exec deploy/api -- sh -c 'wget -qO- -T 5 https://example.com >/dev/null && echo OK || echo BLOCKED'
  echo "## api -> http://1.1.1.1 (BLOCKED 기대)"
  kubectl -n demo exec deploy/api -- sh -c 'wget -qO- -T 5 http://1.1.1.1 >/dev/null && echo OK || echo BLOCKED'
  echo "## Hubble: api 출발 플로우"
  hubble observe --namespace demo --from-label app=api --last 30 -o compact
} 2>&1 | tee evidence/$(date +%Y%m%d)_05_fqdn.txt
```
기대: example.com OK, 1.1.1.1 BLOCKED.
Hubble 에는 DNS 질의가 `to-proxy`·`dns-request proxy FORWARDED` 로 에이전트 안 DNS 프록시를 거친 뒤, 응답 IP 로 가는 443 이 `L3-L4 EGRESS ALLOWED`. example.com 이 BLOCKED 인데 443 플로우가 `FORWARDED` 면 정책이 아니라 클라이언트(busybox wget 의 https 지원) 문제다.
증거: `evidence/20261030_05_fqdn.txt`
끝나면 6단계를 4단계 상태에서 하도록 50 을 지운다: `kubectl delete -f manifests/50-egress-fqdn-example.yaml`

### 6. Hubble Relay 0개 — 조회 계층이 꺼져도 집행은 그대로인가
```bash
{ kubectl -n kube-system get deploy hubble-relay; ./tests/matrix.sh; } 2>&1 | tee evidence/$(date +%Y%m%d)_06_relay_baseline.txt
kubectl -n kube-system scale deploy hubble-relay --replicas=0; sleep 10
{ echo "# relay 0  $(date '+%F %T')"; kubectl -n kube-system get deploy hubble-relay
  ./tests/matrix.sh
  echo "## hubble observe (실패 예상)"; hubble observe --last 5 -o compact
} 2>&1 | tee evidence/$(date +%Y%m%d)_06_relay_zero.txt
kubectl -n kube-system scale deploy hubble-relay --replicas=1
kubectl -n kube-system rollout status deploy/hubble-relay
```
기대: 두 매트릭스가 같다. Relay 0개에서 `hubble observe` 는 실패한다. 15초 넘게 멈춰 있으면 Ctrl+C (앞 출력은 이미 저장됨). Ctrl+C 를 눌렀으면 마지막 두 줄(`scale ... --replicas=1`, `rollout status`)이 실행되지 않았을 수 있으니 직접 다시 실행한다.
끝나면 Hubble 조회 터미널의 port-forward 를 다시 켠다.
이 실습으로 말할 수 있는 범위: Relay(조회 계층)를 꺼도 집행은 변하지 않았다. 에이전트에 내장된 Hubble 서버 장애의 영향은 확인하지 않았다.
증거: `evidence/20261030_06_relay_baseline.txt`, `_06_relay_zero.txt` (`hubble observe` 는 `connection refused` — Relay 파드가 없어져 port-forward 가 끊긴 것)

### 7. 중간 정리 (선택 — 8단계를 이어서 하려면 건너뛴다)
```bash
./teardown.sh
```

---

## 운영 검증 (8~13-2)

전제: 클러스터가 없으면 0단계(`./setup.sh`)부터. Hubble 조회 터미널(`cilium hubble port-forward`) 켜 둔다. 최종 정책 상태에서 시작한다:
```bash
kubectl apply -f manifests/20-default-deny.yaml -f manifests/30-allow-dns.yaml -f manifests/40-allow-flows.yaml
kubectl -n demo get networkpolicy        # 7개 (00, 10, 20×3, 30×2)
```
evidence 파일명은 날짜로 시작하므로 다른 날 돌리면 새 파일이 생긴다.

### 8. 차단 기록 전수 — 매트릭스 전체 동안 DROPPED 를 받아 적는다
확인하는 것: 차단된 시도가 빠짐없이 기록되는가. 4단계 캡처는 매트릭스 뒤 최근 40건만 보므로 비인가 9경로 중 일부만 잡힌다. 캡처를 **먼저** 켜고 매트릭스를 돌리면 9/9 가 되어야 한다.
```bash
hubble observe --namespace demo --verdict DROPPED --follow -o compact --print-node-name=false   > evidence/$(date +%Y%m%d)_08_full_dropped.txt 2>&1 &
CAP=$!; sleep 2
./tests/matrix.sh | tee evidence/$(date +%Y%m%d)_08_full_matrix.txt
sleep 3; kill $CAP
# 집계: 서비스 간 DROPPED 를 출발→도착 쌍으로 요약 (외부 1.1.1.1 제외)
{ echo; echo "## service-to-service DROPPED pairs"
  grep "Policy denied DROPPED" evidence/$(date +%Y%m%d)_08_full_dropped.txt | grep -v "(world)"   | sed -E 's/.*demo\/([a-z]+)-[^ ]+ \(ID:[0-9]+\) <> demo\/([a-z]+)-.*/\1 -> \2/' | sort | uniq -c
} | tee -a evidence/$(date +%Y%m%d)_08_full_matrix.txt
```
기대: 매트릭스는 4단계와 동일(`*` 0개). 집계에 **9개 쌍**(frontend→worker, auth→frontend·api·worker, api→frontend·auth, worker→frontend·auth·api)이 모두 나온다. 쌍마다 3(wget 3초 타임아웃 안의 SYN 재전송 횟수)이면 정상. 9개 미만이면 `sleep 3` 을 늘려 한 번 더.
증거: `evidence/20261101_08_full_dropped.txt`, `_08_full_matrix.txt`

### 9. 플랫폼 트래픽 — default-deny 아래에서 kubelet 헬스체크는 통하는가
확인하는 것: 실습 서비스는 nginx 4개뿐이라 헬스체크·메트릭 수집 같은 **플랫폼 트래픽**이 없다. 실제 클러스터에서 "정상 요청"의 상당수는 이것이다. frontend 에는 Ingress 허용이 하나도 없으므로(최종 정책), 호스트(kubelet)→frontend 의 readinessProbe 가 막히면 Pod 가 Ready 가 아니게 된다.
`10-apps.yaml` 은 건드리지 않고 `kubectl patch` 로 임시 추가했다가 되돌린다.
```bash
kubectl -n demo patch deploy frontend --type=json -p='[{"op":"add","path":"/spec/template/spec/containers/0/readinessProbe","value":{"httpGet":{"path":"/","port":80},"periodSeconds":5,"failureThreshold":2}}]'
kubectl -n demo rollout status deploy/frontend --timeout=120s
sleep 15
{ echo "# platform traffic (readinessProbe under default-deny)  $(date '+%F %T')"
  echo "## pods"; kubectl -n demo get pods -l app=frontend -o wide
  echo "## readiness"; kubectl -n demo describe pod -l app=frontend | grep -E "Readiness|Ready |ContainersReady"
  echo "## flows to frontend (출발이 host 인 줄을 본다)"
  # --to-pod 에 네임스페이스가 들어 있으므로 --namespace 와 같이 쓰면 에러
  hubble observe --to-pod demo/frontend --last 40 -o compact --print-node-name=false
  echo "## flows from reserved:host (identity 1)"
  hubble observe --namespace demo --from-identity 1 --last 20 -o compact --print-node-name=false
  echo "## matrix (변화 없어야 함)"; ./tests/matrix.sh
  echo "## allow-localhost 설정값 (비어 있으면 기본값 auto)"; cilium config view | grep -i localhost
  echo "## host 출발 IP 의 정체 (cilium_host)"; kubectl -n kube-system exec ds/cilium -c cilium-agent -- ip -4 addr show cilium_host
} 2>&1 | tee evidence/$(date +%Y%m%d)_09_platform_probe.txt
# 되돌리기 (10-apps.yaml 원상태와 같아진다)
kubectl -n demo patch deploy frontend --type=json -p='[{"op":"remove","path":"/spec/template/spec/containers/0/readinessProbe"}]'
kubectl -n demo rollout status deploy/frontend --timeout=120s
```
기대: Pod `1/1 Ready`. 5초 간격으로 `<cilium_host IP>:<포트> (host) -> demo/frontend:80 policy-verdict:L3-Only INGRESS ALLOWED (SYN)` 뒤에 `FORWARDED` SYN~FIN. 판정 줄은 SYN 에만. 출발 IP 는 노드 IP(172.18.0.2)가 아니라 `cilium_host` 인터페이스의 `/32` 주소다. 파드 기동 직후 `connection refused` 1회는 nginx 가 80 을 열기 전의 RST 이지 정책 차단(무응답)이 아니다.
이 허용은 Cilium 설정 `allow-localhost`(기본값 `auto`)에 따른 것이다. `policy` 로 바꾸면 헬스체크도 허용 정책이 필요해진다(미실습). 확인한 범위는 같은 노드 kubelet readinessProbe 1종, 단일 노드다. 다른 파드에서 출발하는 플랫폼 트래픽(메트릭·로그 수집)은 이 예외에 해당하지 않는다.
증거: `evidence/20261101_09_platform_probe.txt` — 파일에는 `--namespace` 를 같이 쓴 첫 조회의 오류 줄과 그 뒤 보충 조회 결과가 함께 남아 있다.

### 10. 롤백 세 가지 — 좁은 허용 / default-deny 만 삭제 / 밖에서 보기
확인하는 것: "되돌린다" 가 실제로 어떻게 동작하는가. (a) 오차단 1경로에 **좁은 허용을 더하는** 롤백, (b) default-deny 한 장만 **지우는** 롤백, (c) (b) 상태를 네임스페이스 **밖에서** 본다. (a)와 (b)는 보안 수준이 전혀 다르다.
```bash
# (a) 좁은 허용: 차단 중인 worker→api 를 임시 정책 2장(tests/99-…)으로 연다 → 반영 시간 → 삭제 → 복귀 시간
P() { kubectl -n demo exec -c web deploy/worker -- sh -c "wget -qO- -T 2 http://api.demo.svc.cluster.local >/dev/null 2>&1" 2>/dev/null && echo OK || echo BLOCKED; }
NOW() { python3 -c 'import time;print(f"{time.time():.1f}")'; }
{ echo "# rollback (a) narrow allow  $(date '+%F %T')"
  echo "before: $(P)"
  T0=$(NOW); kubectl apply -f tests/99-tmp-allow-worker-api.yaml
  for i in $(seq 1 20); do r=$(P); echo "$(NOW) $r"; [ "$r" = OK ] && break; done
  echo "apply -> OK 까지: $(python3 -c "print(round($(NOW)-$T0,1))") s (probe 타임아웃 2s 단위 해상도)"
  T0=$(NOW); kubectl delete -f tests/99-tmp-allow-worker-api.yaml
  for i in $(seq 1 20); do r=$(P); echo "$(NOW) $r"; [ "$r" = BLOCKED ] && break; done
  echo "delete -> BLOCKED 까지: $(python3 -c "print(round($(NOW)-$T0,1))") s"
} 2>&1 | tee evidence/$(date +%Y%m%d)_10_rollback_narrow.txt

# (b) 전체 롤백: default-deny 만 지운다 → 매트릭스 → 다시 건다
{ echo "# rollback (b) remove default-deny only  $(date '+%F %T')"
  kubectl delete -f manifests/20-default-deny.yaml; sleep 3
  kubectl -n demo get networkpolicy
  ./tests/matrix.sh
  echo "## restore"; kubectl apply -f manifests/20-default-deny.yaml; sleep 3; ./tests/matrix.sh
} 2>&1 | tee evidence/$(date +%Y%m%d)_10_rollback_full.txt
```
기대 (a): apply 뒤 첫 요청이 OK, delete 뒤 첫 요청이 BLOCKED — 반복 루프가 한 번에 끝난다. 표시되는 초(apply 0.2초, delete 2.2초)는 측정 해상도(kubectl exec 왕복, BLOCKED 판정의 2초 타임아웃)이지 반영 시간이 아니다.
기대 (b): **매트릭스가 변하지 않는다.** 30(DNS 허용, `podSelector: {}` + Egress)이 모든 파드의 Egress 를, 40 이 auth·api·worker 의 Ingress 를 계속 선택하므로 그 방향은 그대로 제한된다. 어떤 정책도 선택하지 않게 되는 것은 frontend 의 Ingress 뿐이고, 이건 네임스페이스 안 매트릭스에는 보이지 않는다 → (c). 즉 default-deny 를 지워도 "적용 전 상태" 로 돌아가지 않고, 적용 전으로 돌아가려면 20·30·40 을 전부 지워야 한다. NetworkPolicy 에는 deny 규칙이 없고, 거부는 "어떤 정책에 선택됐다" 의 결과다.
증거: `evidence/20261101_10_rollback_narrow.txt`, `_10_rollback_full.txt`

```bash
# (c) 밖에서 보기: default 네임스페이스의 임시 파드에서 frontend 로. (b) 상태에서 무엇이 열렸는지 본다
X() { kubectl run xns-probe -n default --rm -i --restart=Never --image=nginx:alpine --command -- sh -c "wget -qO- -T 3 http://frontend.demo.svc.cluster.local >/dev/null 2>&1 && echo OK || echo BLOCKED" 2>/dev/null | grep -oE "OK|BLOCKED"; }
{ echo "# rollback (c) cross-namespace -> frontend  $(date '+%F %T')"
  echo "with 20:    $(X)"
  kubectl delete -f manifests/20-default-deny.yaml; sleep 3
  echo "without 20: $(X)"
  kubectl apply -f manifests/20-default-deny.yaml; sleep 3
  echo "restored:   $(X)"
  kubectl -n demo get networkpolicy | wc -l
} 2>&1 | tee evidence/$(date +%Y%m%d)_10_rollback_crossns.txt
```
기대 (c): `with 20: BLOCKED` → `without 20: OK` → `restored: BLOCKED`, 마지막 줄 8(제목 1 + 정책 7). `OK` 가 두 번 찍히는 것은 `kubectl run --rm -i` 의 출력 중복이고 판정은 같다. default-deny 한 장만 지우면 **내부 시험은 그대로인데 밖에서 frontend 가 열린다** — 오차단은 안 풀리고 보안만 보이지 않게 내려간다.
증거: `evidence/20261101_10_rollback_crossns.txt`
끝나면 최종 상태(20·30·40) 로 돌아와 있어야 한다: `kubectl -n demo get networkpolicy` 7개.

### 11. FQDN 정책 삭제 후 차단 복귀
확인하는 것: 이름 기반 허용(50)을 지우면 새 연결이 바로 막히는가. DNS 허용(30)은 남아 있으므로 이름 조회는 계속 된다.
```bash
F() { kubectl -n demo exec -c web deploy/api -- sh -c "wget -qO- -T 5 https://example.com >/dev/null 2>&1" 2>/dev/null && echo OK || echo BLOCKED; }
{ echo "# fqdn revert  $(date '+%F %T')"
  echo "before 50:    $(F)"
  kubectl apply -f manifests/50-egress-fqdn-example.yaml; sleep 3
  echo "with 50:      $(F)"
  kubectl delete -f manifests/50-egress-fqdn-example.yaml; sleep 3
  echo "after delete: $(F)"
  echo "## api DROPPED flows"; hubble observe --from-pod demo/api --verdict DROPPED --last 10 -o compact --print-node-name=false
} 2>&1 | tee evidence/$(date +%Y%m%d)_11_fqdn_revert.txt
# (선택) TTL 확인 — netshoot 의 dig. TTL 이 짧으면(수십 초) 50 을 다시 걸고 TTL+10초 뒤 F 한 번 더
# kubectl -n demo debug -it deploy/api --image=nicolaka/netshoot --profile=general -- dig +noall +answer example.com
```
기대: before BLOCKED → with 50 OK → after delete BLOCKED. DROPPED 에 `api → <example.com IP>:443 (world) EGRESS DENIED (SYN)` — 이름은 찾았는데(DNS 허용 유지) 연결은 SYN 에서 막힌 것. 확인 범위는 삭제 후 **새** 연결이다. 삭제 순간 이미 열려 있던 연결과 TTL 만료 뒤 동작은 확인하지 않는다.
증거: `evidence/20261101_11_fqdn_revert.txt`

### 12. ICMP — default-deny 아래에서 ping 은 어떻게 되나
확인하는 것: 표준 NetworkPolicy 허용 규칙은 프로토콜+포트(TCP/UDP/SCTP)로 쓰므로 ICMP 는 열 방법이 없다. ICMP 기반 모니터링이 있다면 default-deny 가 끊는 "정상 요청"의 한 갈래다.
```bash
{ echo "# icmp under default-deny  $(date '+%F %T')"
  echo "## frontend -> auth 서비스 이름 (TCP 80 허용 경로인데 ICMP)"; kubectl -n demo exec -c web deploy/frontend -- ping -c 2 -W 2 auth.demo.svc.cluster.local 2>&1
  echo "## frontend -> auth 파드 IP 직접"; kubectl -n demo exec -c web deploy/frontend -- ping -c 2 -W 2 $(kubectl -n demo get pod -l app=auth -o jsonpath='{.items[0].status.podIP}') 2>&1
  echo "## frontend -> 1.1.1.1"; kubectl -n demo exec -c web deploy/frontend -- ping -c 2 -W 2 1.1.1.1 2>&1
  echo "## hubble ICMP"; hubble observe --from-pod demo/frontend --protocol ICMPv4 --last 10 -o compact --print-node-name=false
} 2>&1 | tee evidence/$(date +%Y%m%d)_12_icmp.txt
```
기대: 셋 다 100% loss, Hubble 에 `ICMPv4 EchoRequest … EGRESS DENIED / DROPPED`. frontend→auth 는 TCP 80 이 허용된 경로인데도 ICMP 는 막힌다 — "허용"은 프로토콜+포트 단위다. 파드 IP 로 보낸 것은 목적지가 `demo/auth` 로, 서비스 이름으로 보낸 것은 `10.96.x.x (world)` 로 찍힌다 — 서비스 IP 변환(socket-LB)은 TCP/UDP 포트 단위라 ICMP 는 변환되지 않고 주인 없는 주소로 나간다(13단계).
증거: `evidence/20261101_12_icmp.txt`

### 13. iptables — kube-proxy replacement 에서 서비스 NAT 규칙은 어디 있나
확인하는 것: 서비스 IP→파드 IP 변환 표가 iptables 가 아니라 Cilium 에 있다는 것. 3-1 tcpdump 에 서비스 IP 가 안 보인 이유, 12단계 ping 이 `(world)` 였던 이유와 같다.
```bash
{ echo "# iptables nat on node (kube-proxy replacement)  $(date '+%F %T')"
  echo "## kube-proxy 파드 (없어야 함)"; kubectl -n kube-system get ds kube-proxy 2>&1
  echo "## nat 테이블 체인 목록"; docker exec sec-lab-control-plane iptables -t nat -L -n 2>&1 | grep -E "^Chain" 
  echo "## KUBE-SERVICES 체인 (없거나 비어야 함)"; docker exec sec-lab-control-plane iptables -t nat -L KUBE-SERVICES -n 2>&1 | head -5
  # 출력에 네임스페이스·서비스 이름이 없으므로 헤더(ID)와 서비스 IP 대역(10.96)으로 거른다
  echo "## 비교: Cilium 이 보는 서비스 → 백엔드"; kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg service list 2>&1 | grep -E "ID|10.96" | head -12
} 2>&1 | tee evidence/$(date +%Y%m%d)_13_iptables_nat.txt
```
기대: `kube-proxy` DaemonSet 없음(`NotFound`). nat 테이블에 `KUBE-SERVICES` 체인 없음(`No chain/target/match`; Cilium 자체 체인 `CILIUM_*_nat` 은 있음). `cilium-dbg service list` 에 서비스 IP:포트/프로토콜 → 파드 IP 대응이 있고, CoreDNS 는 53/TCP 와 53/UDP 가 별도 행이다 — 변환 단위가 `IP:포트/프로토콜` 이라는 뜻. 즉 서비스 변환 표는 iptables 가 아니라 Cilium(eBPF 맵)에 있다.
증거: `evidence/20261101_13_iptables_nat.txt`

### 13-1. 포트 스캔 — 침해를 가정한 파드에서 본 default-deny
확인하는 것: 공격자 시점에서 default-deny 가 어떻게 보이는가. 포트가 "닫힘(RST)" 이 아니라 "응답 없음(filtered)" 이라 열거 자체가 안 된다. netshoot 이미지에 nmap 이 있다.
```bash
AUTH_IP=$(kubectl -n demo get pod -l app=auth -o jsonpath='{.items[0].status.podIP}')
API_IP=$(kubectl -n demo get pod -l app=api -o jsonpath='{.items[0].status.podIP}')
# kubectl debug 는 Deployment 가 아니라 파드 이름을 받는다
WPOD=$(kubectl -n demo get pod -l app=worker -o jsonpath='{.items[0].metadata.name}')
{ echo "# port scan from worker (compromised) under default-deny  $(date '+%F %T')  auth=$AUTH_IP api=$API_IP pod=$WPOD"
  # -i 로 붙으면 짧은 명령의 출력을 놓칠 수 있다. 이름(-c)을 붙여 띄우고 로그를 끝까지 따라간다. netadmin = SYN 스캔에 필요한 raw 소켓 권한
  kubectl -n demo debug -q $WPOD -c scan1 --image=nicolaka/netshoot --profile=netadmin -- \
    nmap -Pn -sS -p 80,443,8080 --max-retries 1 --host-timeout 20s $AUTH_IP $API_IP
  sleep 3; kubectl -n demo logs -f $WPOD -c scan1
  echo "## hubble: worker 출발 DROPPED"; hubble observe --from-pod demo/worker --verdict DROPPED --last 15 -o compact --print-node-name=false
} 2>&1 | tee evidence/$(date +%Y%m%d)_13-1_portscan_deny.txt
```
기대: 6개(2 호스트 × 3 포트) 모두 `filtered` — 실제로 듣고 있는 80 도. SYN 이 worker 출구에서 버려져 응답이 없다. Hubble 에 `worker → auth/api:80·443·8080 … EGRESS DENIED (SYN)`. nmap 의 역방향 DNS 로 `10-244-0-x.auth.demo.svc.cluster.local` 처럼 서비스 이름은 드러난다 — DNS 는 허용돼 있으므로 이름 정찰은 막지 못한다. `-Pn` 은 호스트 탐색(ICMP)을 건너뛴다(12단계에서 ICMP 가 막히므로 없으면 스캔을 안 한다).
증거: `evidence/20261101_13-1_portscan_deny.txt` (`--last 15` 라 SYN 24줄 중 15줄만 보인다)

### 13-2. 같은 스캔, 정책 없음 — 비교 기준
확인하는 것: 정책이 없을 때 공격자에게 무엇이 보이는가. default-deny 만 지워서는 비교가 안 된다(10b — 30 이 worker 의 Egress 를 계속 선택). 20·30·40 을 전부 내렸다가 다시 건다.
```bash
{ echo "# port scan from worker WITHOUT any policy  $(date '+%F %T')  auth=$AUTH_IP api=$API_IP pod=$WPOD"
  kubectl delete -f manifests/40-allow-flows.yaml -f manifests/30-allow-dns.yaml -f manifests/20-default-deny.yaml; sleep 3
  kubectl -n demo get networkpolicy 2>&1
  kubectl -n demo debug -q $WPOD -c scan2 --image=nicolaka/netshoot --profile=netadmin -- \
    nmap -Pn -sS -p 80,443,8080 --max-retries 1 --host-timeout 20s $AUTH_IP $API_IP
  sleep 3; kubectl -n demo logs -f $WPOD -c scan2
  echo "## restore"; kubectl apply -f manifests/20-default-deny.yaml -f manifests/30-allow-dns.yaml -f manifests/40-allow-flows.yaml; sleep 3
  kubectl -n demo get networkpolicy | wc -l
} 2>&1 | tee evidence/$(date +%Y%m%d)_13-2_portscan_nopolicy.txt
```
기대: `No resources found` → 두 호스트 모두 `80/tcp open`, `443·8080 closed`(RST 수신), 스캔 0.1초 미만 → 복구 후 8. 정책 적용(13-1)과 비교하면 open/closed 가 전부 filtered 로 바뀌고, 시도는 Hubble 에 남는다.
증거: `evidence/20261101_13-2_portscan_nopolicy.txt`

### 14. IPsec 투명 암호화 — 암호화는 접근통제를 대신하는가 (별도 2노드 클러스터)
확인하는 것: 노드 사이 구간에 무엇이 지나가는가, 종단에서는 어떻게 보이는가, 암호화한 상태에서도 정책 판정이 그대로인가. Cilium IPsec은 같은 노드로 가는 패킷을 암호화하지 않는다(공식 문서). 그래서 단일 노드 `sec-lab`이 아니라 2노드 `sec-ipsec`에서 한다. 메모리를 위해 `sec-lab`은 먼저 지운다(`./teardown.sh`).
⚠️ 14단계 evidence(`20261103_14_*`)는 본문 3.3·그림 4 가 인용하는 원본이다. 14-0~14-2 블록은 같은 이름으로 덮어쓰므로, 다시 실행할 때는 `tee` 경로를 `/tmp/` 로 바꾼다.

```bash
# 14-0. 2노드 클러스터 + 사전 공유 키(Secret) + IPsec 을 켠 Cilium
docker pull nicolaka/netshoot
kind create cluster --config kind-config-ipsec.yaml
kind load docker-image nicolaka/netshoot --name sec-ipsec
# 키 값은 화면·evidence 에 남기지 않는다. key-id 3, '+' = 터널별 키 파생, AES-GCM 128
kubectl create -n kube-system secret generic cilium-ipsec-keys \
  --from-literal=keys="3+ rfc4106(gcm(aes)) $(dd if=/dev/urandom count=20 bs=1 2> /dev/null | xxd -p -c 64) 128"
cilium install --version 1.20.1 \
  --set kubeProxyReplacement=true \
  --set k8sServiceHost=sec-ipsec-control-plane --set k8sServicePort=6443 \
  --set encryption.enabled=true --set encryption.type=ipsec \
  --set hubble.enabled=true --set hubble.relay.enabled=true --set hubble.ui.enabled=false
cilium status --wait
{ echo "# ipsec setup  $(date '+%F %T')"
  echo '## nodes'; kubectl get nodes -o wide
  echo; echo '## cilium status'; cilium status 2>&1
  echo; echo '## enable-ipsec'; kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.enable-ipsec}{"\n"}'
  echo; echo '## encrypt status'; kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg encrypt status 2>&1
  echo; echo '## SA (키 줄 제외)'; docker exec sec-ipsec-worker ip xfrm state | grep -vE 'aead|enc |auth' | head -20
  echo; echo '## secret (값 미출력)'; kubectl -n kube-system get secret cilium-ipsec-keys
} 2>&1 | tee evidence/$(date +%Y%m%d)_14_ipsec_setup.txt
```
기대: 노드 2개 Ready, `Encryption: IPsec`, `Errors: 0`. SA 는 방향마다 하나씩(`src A dst B` / `src B dst A`), `proto esp spi 0x00000003 ... mode tunnel`, `anti-replay`, `replay_window`. SPI 3 은 Secret 의 key-id 3 이다. 저장 뒤 파일에 긴 hex 키가 없는지 확인한다. Hubble 조회 터미널은 `cilium status` 에서 Relay 가 OK 가 된 뒤 켠다(설치 중에는 relay 파드가 노드에 배치되지 않아 `does not have a host assigned` 로 실패한다).

```bash
# 14-1. 서로 다른 노드에 파드 2개, 노드 링크와 파드 안을 동시에 캡처
kubectl apply -f manifests/00-namespace.yaml
kubectl -n demo run auth --image=nginx:alpine --labels=app=auth --overrides='{"spec":{"nodeName":"sec-ipsec-worker"}}'
kubectl -n demo run frontend --image=nginx:alpine --labels=app=frontend --overrides='{"spec":{"nodeName":"sec-ipsec-control-plane"}}'
kubectl -n demo wait --for=condition=Ready pod/auth pod/frontend --timeout=120s
AUTH_IP=$(kubectl -n demo get pod auth -o jsonpath='{.status.podIP}')
NODE_CP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' sec-ipsec-control-plane)
F="host $NODE_CP and (esp or tcp port 80 or udp port 8472 or udp port 500 or udp port 4500)"
PCAP=pcap$(date +%H%M%S)
docker rm -f cap-out cap-in >/dev/null 2>&1
{ echo "# ipsec direction split  $(date '+%F %T')  auth=$AUTH_IP"
  # worker 노드에서 나가는 것(-Q out)과 들어오는 것(-Q in)을 따로 캡처한다
  docker run -d --name cap-out --net container:sec-ipsec-worker --cap-add NET_ADMIN --cap-add NET_RAW nicolaka/netshoot timeout 40 tcpdump -nn -l -Q out -i eth0 "$F" >/dev/null
  docker run -d --name cap-in  --net container:sec-ipsec-worker --cap-add NET_ADMIN --cap-add NET_RAW nicolaka/netshoot timeout 40 tcpdump -nn -l -Q in  -i eth0 "$F" >/dev/null
  kubectl -n demo debug auth -c $PCAP -q --image=nicolaka/netshoot --profile=netadmin -- timeout 40 tcpdump -nn -l -A -i eth0 -c 8 tcp port 80 >/dev/null
  sleep 15
  for i in 1 2 3; do kubectl -n demo exec frontend -- wget -qO- -T 3 http://$AUTH_IP >/dev/null && echo "req $i OK" || echo "req $i BLOCKED"; done
  sleep 25
  echo; echo '## worker OUT (응답 auth→frontend)'; docker logs cap-out 2>&1 | grep -vE '^(tcpdump|listening)' | head -12
  echo; echo '## worker IN (요청 frontend→auth)'; docker logs cap-in 2>&1 | grep -vE '^(tcpdump|listening)' | head -12
  docker rm -f cap-out cap-in >/dev/null
  echo; echo '## inside auth pod'; kubectl -n demo logs auth -c $PCAP 2>&1 | grep -E 'IP |GET|HTTP' | head -8
  echo; echo '## SA counters (키 줄 제외)'; docker exec sec-ipsec-worker ip -s xfrm state | grep -vE 'aead|enc |auth' | grep -E 'src|lifetime current|bytes|packets' | head -12
} 2>&1 | tee evidence/$(date +%Y%m%d)_14_ipsec_direction.txt
```
기대: `req 1~3 OK`. **OUT 은 `ESP(spi=0x00000003,seq=…)` 만** 있다. IN 에는 ESP 줄과 평문 VXLAN(8472) 줄이 쌍으로 있다. 평문 줄은 커널이 복호화한 뒤 같은 eth0 로 다시 들어온 사본이다. 선 위로 평문이 지나간 것이 아니다. UDP 500·4500(IKE)은 0줄이다. 파드 안에는 `GET / HTTP/1.1`, `HTTP/1.1 200 OK` 평문이 있다. SA 카운터는 방향마다 따로 늘고, 수명 한도는 `INF` 다.
방향을 나누지 않고 한 번에 캡처하면 수신 쪽 사본 때문에 "평문이 지나간다"로 잘못 읽을 수 있다. 실제로 그렇게 보였던 첫 캡처가 `_14_ipsec_wire.txt` 다. 이 파일에는 VXLAN `vni 10904` 와 Hubble frontend `ID:10904` 가 같다는 것과 `to-overlay FORWARDED` 도 남아 있다.

```bash
# 14-2. 암호화 상태에서도 정책이 막는가
AUTH_IP=$(kubectl -n demo get pod auth -o jsonpath='{.status.podIP}')
P() { kubectl -n demo exec frontend -- wget -qO- -T 3 http://$AUTH_IP >/dev/null 2>&1 && echo OK || echo BLOCKED; }
{ echo "# policy under ipsec  $(date '+%F %T')  auth=$AUTH_IP"
  echo "before:            $(P)"
  kubectl apply -f manifests/20-default-deny.yaml; sleep 3
  echo "with default-deny: $(P)"
  echo '## hubble DROPPED'; hubble observe --from-pod demo/frontend --verdict DROPPED --last 6 -o compact
  kubectl delete -f manifests/20-default-deny.yaml; sleep 3
  echo "after delete:      $(P)"
} 2>&1 | tee evidence/$(date +%Y%m%d)_14_ipsec_policy.txt

# 14-3. 정리
kind delete cluster --name sec-ipsec
```
기대: `OK → BLOCKED → OK`. Hubble 에 `EGRESS DENIED` / `Policy denied DROPPED (TCP Flags: SYN)` 가 남는다. 기밀성(암호화)과 접근통제(정책)는 서로 다른 통제다.
확인 범위: 노드 2개, 파드 1쌍, 요청 몇 건. 키 교체, 처리량·지연, 노드 간 정책 반영 시간은 확인하지 않았다.
증거: `evidence/20261103_14_ipsec_setup.txt`, `_14_ipsec_wire.txt`, `_14_ipsec_direction.txt`, `_14_ipsec_policy.txt`

#### 14-4. 같은 노드의 다른 파드도 같은 SA 로 암호화되는가 (11/3 추가 — 14-3 정리 전에 실행)
확인하는 것: 14-1 은 frontend 한 파드만 보냈다. 같은 CP 노드에 라벨이 다른 파드(`other`)를 하나 더 띄워, 두 파드의 요청이 같은 SA(같은 SPI·같은 키)로 암호화되는지 본다. IPsec 용어로는 SAD(`ip xfrm state`), SPD(`ip xfrm policy`), SPI, 순번(seq)을 확인한다. 키 값은 출력하지 않고, 저장 뒤 긴 hex 가 있으면 실패로 끝난다. 같은 날 다시 돌리면 멈추고, 덮어쓰려면 `FORCE=1` 을 준다. Hubble 은 노드의 Cilium 에이전트 안에서 실행하므로 port-forward 가 필요 없다.
```bash
./tests/ipsec-samesa.sh    # 14-1 의 auth·frontend 가 떠 있고, demo 에 NetworkPolicy 가 없어야 한다
```
기대: SAD 의 인바운드 SA 는 `src <CP 노드 IP> dst <worker 노드 IP> … spi 0x00000003 … mode tunnel` — 노드 IP 쌍으로 정해진다. SPD 에는 노드 IP 쌍(`/32`)으로 고르는 out 정책과 파드 대역(`dst 10.244.0.0/24`)으로 고르는 out 정책이 함께 있다. 실제로 쓰인 것은 노드 IP 쌍 쪽 SA 다(`oseq 0x90`, 파드 대역 쪽은 `0x0`). 인바운드 SA 카운터(순번·바이트·패킷)는 frontend 요청 뒤와 other 요청 뒤에 모두 늘어난다. auth 파드 안에서는 출발 IP 가, Hubble 에서는 보안 ID 가 두 파드끼리 다르다. 즉 접근통제는 두 파드를 구분하지만, 암호화(SA)는 구분하지 않는다.
확인 범위: 노드 2개, 같은 노드의 파드 2개, 요청 각 3회. SA 카운터에는 같은 구간의 다른 노드 간 트래픽도 섞인다. 그래서 두 파드의 요청이 그 SA 를 지났다는 근거는 ① CP→worker 방향에서 실제로 쓰인 SA 가 하나뿐이고(다른 하나는 순번 0) ② 카운터 증가와 시각이 맞는 평문 SYN 이 auth 파드 안에 있다는 것을 함께 본 것이다. 노드 링크 캡처는 `esp` 필터라 ESP 가 아닌 패킷은 보지 않는다(ESP 만 지나간다는 확인은 14-1). 캡처·Hubble 시각은 노드 기준 UTC, 파일 머리 시각은 맥 기준 KST 다. Hubble 절은 `--last 40` 이라 같은 날 앞선 실행의 줄이 섞일 수 있다(시각으로 구분).
증거: `evidence/20261103_14-4_ipsec_samesa.txt`

### 15. 정리
```bash
./teardown.sh
```

## matrix.sh 비고
10/30 에 `probe`·dns 의 `kubectl exec` 에 `-c web` 과 `2>/dev/null` 을 추가했다(임시 컨테이너가 붙은 뒤 stderr 가 표에 섞이던 것 방지). 판정 로직·기대값은 그대로 — `evidence/20261030_06_matrix_fixed_check.txt` ↔ `_04_final.txt` 로 동일 확인. 그 이전 evidence 중 `2>&1` 로 저장한 파일에는 stderr 줄이 섞여 있을 수 있고, 값은 OK/BLOCKED 칸으로 읽는다. 한계: kubectl 자체 오류(클러스터 접속 실패 등)도 BLOCKED 로만 보인다 → 「막혔을 때」.

## 롤백 (5장 "롤백 기준"의 실체)
정책은 파일 단위라 롤백도 파일 단위다. 두 종류가 있고 보안 수준이 다르다 — 실측은 10단계.
```bash
# (a) 좁은 허용: 오차단 난 경로만 연다. default-deny 는 유지 (보안 수준 유지)
kubectl apply -f <그 경로의 Ingress+Egress 허용 2장>
# (b) 전체 롤백: 네임스페이스의 정책 파일을 전부 지운다 (적용 전 수준으로 복귀)
kubectl delete -f manifests/40-allow-flows.yaml -f manifests/30-allow-dns.yaml -f manifests/20-default-deny.yaml
```
`20-default-deny` 만 지우는 것은 전체 롤백이 아니다(10b·10c 참고).

## 막혔을 때
- `cilium status` 가 준비되지 않음: `kubectl -n kube-system get pods` 로 cilium 파드 로그 확인. Apple Silicon 이미지 문제면 `cilium install --version <안정 버전>` 지정.
- `cilium install` 에서 k8sServiceHost 오류: `docker inspect sec-lab-control-plane | grep IPAddress` 로 IP 확인 후 `--set k8sServiceHost=<IP>`.
- matrix.sh 가 전부 BLOCKED 인데 정책이 없음: Cilium 이 CNI 로 잡히지 않은 것. `kubectl -n demo get pods -o wide` 에서 IP 가 없으면 setup 부터 다시.
- Hubble 에 아무것도 안 찍힘: Hubble 조회 터미널의 `cilium hubble port-forward` 가 살아 있는지, `hubble status`.
- `hubble observe` 가 `filters --to-pod and --namespace cannot be combined`: `--to-pod`/`--from-pod` 값에 네임스페이스가 포함되므로 `--namespace` 를 뺀다.
- `kubectl debug` 가 `Kind=Deployment not supported`: 파드 이름을 넘긴다. 출력이 비어 있으면 `-c <이름>` 으로 띄우고 `kubectl logs -f <pod> -c <이름>`.
- 조회 결과가 예상보다 적음: `--last N` 은 버퍼 끝 N줄이다. 전수가 필요하면 8단계처럼 `--follow` 로 먼저 캡처를 켠다.

## 용어
- **Pod**: 컨테이너가 도는 최소 단위. **Deployment**: Pod N개를 유지하는 선언. **Service**: Pod 앞의 고정 이름·주소.
- **NetworkPolicy**: 쿠버네티스의 방화벽 규칙표. IP 대신 라벨로 "이 파드가 저 파드로 몇 번 포트를 보낼 수 있다"를 쓴다. 허용 규칙만 있고, 어떤 파드의 한 방향에 규칙이 걸리면 그 방향은 적힌 것만 통과한다. A→B 는 A 의 Egress 와 B 의 Ingress 가 둘 다 허용해야 한다. 규칙일 뿐 집행은 CNI가 한다. https://kubernetes.io/docs/concepts/services-networking/network-policies/
- **CNI**: Pod 네트워크를 만들고 정책을 집행하는 플러그인. kind는 v0.24.0부터 kube-network-policies로 NetworkPolicy를 기본 지원한다(kind 릴리스 노트). 이 실습에서 kindnet을 끈 이유는 Cilium을 CNI로 올리기 위해서다.
- **Cilium**: eBPF 기반 CNI. 커널에서 정책을 집행한다(사이드카 없음). **Hubble**: Cilium의 플로우 관측 도구.
- **Policy Audit Mode**: 정책을 집행하지 않고 "막혔을 연결"만 기록하는 Cilium 모드. 운영에는 비권장, 도입 전 관찰용.
- **CiliumNetworkPolicy**: Cilium 전용 확장 정책. FQDN·L7 등 표준 NetworkPolicy 가 못 하는 것.
