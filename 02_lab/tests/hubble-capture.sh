#!/usr/bin/env bash
# Hubble 플로우 캡처 — 매트릭스 테스트 직후 실행해서 verdict 를 남긴다
# 사용: ./tests/hubble-capture.sh [DROPPED|FORWARDED|AUDIT] | tee evidence/$(date +%Y%m%d)_hubble_<verdict>.txt
# 사전: cilium hubble port-forward &   (4245 포트)
set -uo pipefail
VERDICT=${1:-DROPPED}
echo "# hubble observe  verdict=$VERDICT  $(date '+%Y-%m-%d %H:%M:%S')"
hubble observe --namespace demo --verdict "$VERDICT" --last 40 \
  -o compact --print-node-name=false 2>&1
echo
echo "# policy-verdict 이벤트만 (정책이 어떤 판정을 내렸는지):"
hubble observe --namespace demo --type policy-verdict --last 40 -o compact 2>&1
