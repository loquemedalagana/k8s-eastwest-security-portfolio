#!/usr/bin/env bash
# 연결 매트릭스 테스트 — 4개 서비스 간 12개 경로 + egress(외부) + DNS
# 각 Pod 안에서 busybox wget 으로 HTTP 요청. 3초 안에 응답이 없으면 BLOCKED.
# 허용 경로 성공(가용성)과 차단 경로 실패(통제)를 한 표에서 둘 다 본다.
# 사용: ./tests/matrix.sh | tee evidence/$(date +%Y%m%d)_<단계>.txt
set -uo pipefail
NS=demo
SVCS=(frontend auth api worker)
EXT_IP=1.1.1.1          # 외부 egress 확인용 (DNS 의존 없음)
TIMEOUT=3

# 기대값 (최종 정책 적용 후). 관찰 단계에서는 전부 OK가 정상.
expected() {
  case "$1->$2" in
    frontend-\>auth|frontend-\>api|api-\>worker) echo OK ;;
    *) echo BLOCKED ;;
  esac
}

probe() { # src dst-url
  kubectl -n "$NS" exec -c web "deploy/$1" -- sh -c "wget -qO- -T $TIMEOUT '$2' >/dev/null 2>&1" 2>/dev/null && echo OK || echo BLOCKED
}

echo "# connection matrix  $(date '+%Y-%m-%d %H:%M:%S')  cluster=$(kubectl config current-context)"
echo "# policies in $NS:"
kubectl -n "$NS" get networkpolicy,ciliumnetworkpolicy 2>/dev/null | sed 's/^/#   /'
echo
printf "%-10s" "src\\dst"; for d in "${SVCS[@]}"; do printf "%-10s" "$d"; done; printf "%-10s%-10s\n" "egress" "dns"
for s in "${SVCS[@]}"; do
  printf "%-10s" "$s"
  for d in "${SVCS[@]}"; do
    if [ "$s" = "$d" ]; then printf "%-10s" "-"; continue; fi
    r=$(probe "$s" "http://$d.$NS.svc.cluster.local")
    e=$(expected "$s" "$d")
    mark=""; [ "$r" != "$e" ] && mark="*"
    printf "%-10s" "$r$mark"
  done
  r=$(probe "$s" "http://$EXT_IP")
  printf "%-10s" "$r"
  dns=$(kubectl -n "$NS" exec -c web "deploy/$s" -- sh -c "nslookup kubernetes.default.svc.cluster.local >/dev/null 2>&1" 2>/dev/null && echo OK || echo BLOCKED)
  printf "%-10s\n" "$dns"
done
echo
echo "# 범례: OK=응답 수신, BLOCKED=${TIMEOUT}s 내 응답 없음, *=최종 정책 기대값과 다름 (관찰 단계에서는 * 가 많이 뜨는 것이 정상)"
echo "# 기대값(최종): frontend->auth OK, frontend->api OK, api->worker OK, 나머지 BLOCKED, egress 전부 BLOCKED, dns 전부 OK"
