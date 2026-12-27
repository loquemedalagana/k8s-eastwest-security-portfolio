#!/usr/bin/env bash
# 14-4 (추가 실습). 같은 노드의 "다른 파드"가 보낸 패킷도 같은 SA(같은 SPI·같은 키)로 암호화되는가
#
# 확인하는 것 (보안기사 IPsec 용어로)
#   - SAD(ip xfrm state): SA 는 무엇으로 고르나 — src/dst 가 노드 IP 인가 파드 IP 인가, SPI, 모드(tunnel)
#   - SPD(ip xfrm policy): 어떤 트래픽을 어느 SA 로 보내라는 규칙인가 — 선택자(selector), 방향(out/in/fwd)
#   - 두 파드(frontend, other)가 각각 요청을 보낼 때 같은 인바운드 SA 의 바이트·패킷 카운터가 둘 다 늘어나는가
#   - 바깥(노드 링크)에서는 둘 다 같은 SPI 의 ESP 로만 보이고, 안쪽(auth 파드)에서는 출발 파드 IP 가 다르게 보이는가
#   - Hubble 은 두 파드를 서로 다른 보안 ID 로 구분하는가 (접근통제는 파드를 구분하고, 암호화는 구분하지 않는다)
#
# 전제: README 14-0 으로 sec-ipsec 클러스터(IPsec 켠 Cilium)가 떠 있고, 14-1 의 auth(worker 노드)·frontend(CP 노드)가 있다.
#       demo 네임스페이스에 NetworkPolicy 가 없어야 한다(14-2 를 했다면 정책을 지우고 실행).
# 키 값은 출력하지 않는다. 끝에 evidence 파일에 키처럼 보이는 긴 hex 가 있는지 검사한다.
set -uo pipefail
cd "$(dirname "$0")/.."

CP=sec-ipsec-control-plane
WK=sec-ipsec-worker
OUT=evidence/$(date +%Y%m%d)_14-4_ipsec_samesa.txt
if [ -e "$OUT" ] && [ "${FORCE:-0}" != 1 ]; then echo "!! $OUT 가 이미 있다. 덮어쓰려면 FORCE=1 ./tests/ipsec-samesa.sh"; exit 1; fi
NOKEY='aead|enc |auth |auth-trunc|comp '

kubectl config use-context kind-sec-ipsec >/dev/null 2>&1 || { echo "!! kind-sec-ipsec 컨텍스트 없음 — README 14-0 먼저"; exit 1; }
if [ -n "$(kubectl -n demo get networkpolicy -o name 2>/dev/null)" ]; then
  echo "!! demo 에 NetworkPolicy 가 있다. 이 실습은 정책 없이 두 파드가 모두 auth 에 닿아야 한다:"
  kubectl -n demo get networkpolicy; exit 1
fi
kubectl -n demo get pod auth frontend >/dev/null 2>&1 || { echo "!! auth/frontend 파드 없음 — README 14-1 의 kubectl run 두 줄 먼저"; exit 1; }

# 같은 CP 노드에 "다른 파드" 하나 더 (라벨이 다르므로 Hubble 보안 ID 도 다를 것)
kubectl -n demo get pod other >/dev/null 2>&1 || \
  kubectl -n demo run other --image=nginx:alpine --labels=app=other --overrides='{"spec":{"nodeName":"'$CP'"}}'
kubectl -n demo wait --for=condition=Ready pod/auth pod/frontend pod/other --timeout=120s

AUTH_IP=$(kubectl -n demo get pod auth -o jsonpath='{.status.podIP}')
FE_IP=$(kubectl -n demo get pod frontend -o jsonpath='{.status.podIP}')
OT_IP=$(kubectl -n demo get pod other -o jsonpath='{.status.podIP}')
NODE_CP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $CP)
NODE_WK=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $WK)
CIL_WK=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=$WK -o jsonpath='{.items[0].metadata.name}')

# worker 의 인바운드 SA(CP → worker) 카운터만 뽑는다. 키 줄은 버린다.
sa_in() {  # 전체 SAD 에서 "src CP dst WK" 블록만 잘라 낸다 (필터 인자 대신 awk — iproute2 버전 차이 회피)
  docker exec $WK ip -s xfrm state | grep -vE "$NOKEY" \
    | awk -v h="src $NODE_CP dst $NODE_WK" 'index($0,h)==1{p=1;print;next} /^src /{p=0} p' \
    | grep -E "^src|proto esp| seq |lifetime current|bytes|packets"
}
req() {  # $1 = 파드 이름. 3회 요청
  for i in 1 2 3; do kubectl -n demo exec $1 -- wget -qO- -T 3 http://$AUTH_IP >/dev/null && echo "  $1 req $i OK" || echo "  $1 req $i FAIL"; done
}

docker rm -f cap-wire >/dev/null 2>&1
PCAP=samesa$(date +%H%M%S)
{
  echo "# 14-4 same SA for different pods on the same node  $(date '+%F %T')"
  echo "# node CP=$NODE_CP  node WK=$NODE_WK  auth=$AUTH_IP(WK)  frontend=$FE_IP(CP)  other=$OT_IP(CP)"
  echo
  echo "## 1. SAD — worker 노드의 SA 전체 (키 줄 제외). src/dst 가 노드 IP 인지, SPI·mode 를 본다"
  docker exec $WK ip xfrm state 2>&1 | grep -vE "$NOKEY"
  echo
  echo "## 2. SPD — worker 노드의 정책 (어떤 트래픽을 어느 SA 로 보내는가). 키 없음"
  docker exec $WK ip xfrm policy 2>&1 | head -40
  echo
  echo "## 3. 캡처 시작 — 노드 링크(worker 로 들어오는 ESP)와 auth 파드 안(평문)을 동시에"
  docker run -d --name cap-wire --net container:$WK --cap-add NET_ADMIN --cap-add NET_RAW nicolaka/netshoot \
    timeout 60 tcpdump -nn -l -Q in -i eth0 "esp and host $NODE_CP" >/dev/null
  kubectl -n demo debug auth -c $PCAP -q --image=nicolaka/netshoot --profile=netadmin -- \
    timeout 60 tcpdump -nn -l -i eth0 "tcp port 80 and tcp[tcpflags] & tcp-syn != 0" >/dev/null
  sleep 12
  echo
  echo "## 4. 인바운드 SA 카운터 — 요청 전"; sa_in
  echo
  echo "## 5. frontend 에서 3회 ($(date +%T))"; req frontend
  sleep 2; echo "## 6. 인바운드 SA 카운터 — frontend 뒤"; sa_in
  echo
  echo "## 7. other 에서 3회 ($(date +%T))"; req other
  sleep 2; echo "## 8. 인바운드 SA 카운터 — other 뒤"; sa_in
  sleep 40
  echo
  echo "## 9. 노드 링크(worker IN) — ESP 만, 바깥 IP 는 노드끼리, SPI 확인"
  docker logs cap-wire 2>&1 | grep -vE '^(tcpdump|listening)' | head -30
  docker rm -f cap-wire >/dev/null
  echo
  echo "## 10. auth 파드 안 — 평문 SYN 의 출발 IP (frontend=$FE_IP, other=$OT_IP)"
  kubectl -n demo logs auth -c $PCAP 2>&1 | grep -E 'IP ' | head -12
  echo
  echo "## 11. Hubble(worker 노드 에이전트) — 두 출발 파드의 보안 ID"
  kubectl -n kube-system exec $CIL_WK -c cilium-agent -- hubble observe --to-pod demo/auth --protocol tcp --last 40 -o compact 2>&1 \
    | grep -E 'SYN\)' | grep -vE 'ACK' | head -12
} 2>&1 | tee "$OUT"

# 키 누출 검사: 32자 이상 연속 hex(0x 접두 포함)가 있으면 실패
if grep -Eq '(0x)?[0-9a-f]{32,}' "$OUT"; then
  echo "!! $OUT 에 키처럼 보이는 긴 hex 가 있다. 커밋하지 말고 확인할 것:"; grep -nE '(0x)?[0-9a-f]{32,}' "$OUT" | head
  exit 1
fi
echo "== 저장: $OUT (키 검사 통과)"
