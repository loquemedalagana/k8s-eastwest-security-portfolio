#!/usr/bin/env bash
# 0단계: kind 클러스터 생성 + Cilium 설치 + Hubble 활성화 + 샘플 서비스 배포
# 사용: ./setup.sh
# 소요: 3~10분 (이미지 다운로드 포함). 1시간 이상 막히면 중단하고 README의 "막혔을 때" 참고.
set -euo pipefail
cd "$(dirname "$0")"

CLUSTER=sec-lab
need() { command -v "$1" >/dev/null || { echo "[!] $1 이(가) 없습니다. brew install $2"; exit 1; }; }
need docker docker; need kind kind; need kubectl kubectl; need cilium cilium-cli; need hubble hubble

echo "== [1/5] kind 클러스터 생성 (기본 CNI 없음)"
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  echo "   이미 존재: $CLUSTER (재생성하려면 ./teardown.sh 먼저)"
else
  kind create cluster --config kind-config.yaml
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null

echo "== [2/5] Cilium 설치 (Hubble 포함)"
# kube-proxy 없음 → kubeProxyReplacement 필요. k8sServiceHost/Port는 kind control-plane 컨테이너 주소.
cilium install \
  --set kubeProxyReplacement=true \
  --set k8sServiceHost="${CLUSTER}-control-plane" \
  --set k8sServicePort=6443 \
  --set hubble.enabled=true \
  --set hubble.relay.enabled=true \
  --set hubble.ui.enabled=false
echo "   Cilium 준비 대기..."
cilium status --wait

echo "== [3/5] Hubble 활성화 확인"
cilium hubble enable --relay 2>/dev/null || true
cilium status --wait >/dev/null

echo "== [4/5] 샘플 서비스 배포 (namespace: demo, 서비스 4개)"
kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/10-apps.yaml
kubectl -n demo rollout status deploy --timeout=180s

echo "== [5/5] 상태"
kubectl -n demo get pods -o wide
echo
echo "완료. 다음은 README.md 의 '실행 순서' 1~7 을 따른다. 요약:"
echo "  1) 정책 없음:        ./tests/matrix.sh | tee evidence/\$(date +%Y%m%d)_01_no_policy.txt"
echo "  2) Policy Audit Mode: README '2. 관찰(Policy Audit Mode)' → evidence/*_02_audit_*.txt"
echo "  3) default-deny 만:   README '3. default-deny 만 집행'     → evidence/*_03_deny_only*.txt"
echo "  4) 최종 정책:         README '4. DNS 허용 + 명시 허용'     → evidence/*_04_final*.txt"
echo "  5) FQDN egress, 6) Hubble Relay 0개, 7) ./teardown.sh"
