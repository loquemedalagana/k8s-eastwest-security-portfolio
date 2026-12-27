#!/usr/bin/env bash
# 클러스터 삭제. evidence/ 와 manifests/ 는 남는다.
set -euo pipefail
kind delete cluster --name sec-lab
