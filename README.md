# Kubernetes East-West 통신 가시성 및 네트워크 통제 설계

가용성을 해치지 않으면서 쿠버네티스 내부(East-West) 통신의 보안 가시성과 접근 통제를 확보하는 아키텍처 설계 및 로컬 검증 포트폴리오 프로젝트입니다.

- **프로젝트 기간:** 2026.10.29 – 2026.11.05 *(로컬 실습 검증 10/29–11/03, 설계 문서화 11/05)*
- **기획 배경:** 정보보안기사 실기 준비와 병행하며, 교재 속 보안 이론(OSI 계층, 패킷 필터링 vs 게이트웨이, IDS/IPS, 제로트러스트 PDP/PEP, IPsec ESP, ISMS-P)이 실제 쿠버네티스·eBPF 환경에서 어떻게 동작하고 어디서 어긋나는지 로컬 클러스터로 직접 검증하고 설계로 옮긴 프로젝트입니다.

## 핵심 내용
- **통제 구조:** Git 기반 정책 선언(PDP) → 각 노드 커널 eBPF 집행(PEP) → Hubble 플로우 기록
- **가용성 우선:** 관찰 모드(Policy Audit Mode)로 오차단을 먼저 검증한 뒤 단계적 집행, 지표별 임계치에 따른 두 단계 롤백
- **로컬 검증 (`02_lab/`):** `kind + Cilium 1.20.1 + Hubble` 환경에서 4개 서비스(`frontend`, `auth`, `api`, `worker`) 대상 12경로 → 3경로 축소, DNS 오차단 원인 분석, 포트 스캔 전후, 2노드 IPsec 암호화 검증 완료 (증거 로그 35건 + `SHA256SUMS`)

## 역할과 AI 도구 사용
- **[김승원](https://github.com/loquemedalagana):** 실습 범위와 검사 항목 결정, 클러스터 구성, 공격·차단 실험 실행, 결과 확인
- **[박강혁](https://github.com/ParkGangHyeok):** 컴플라이언스 매핑, 본문의 법규 부분
- **AI 도구:** 스크립트와 문서 초안은 Claude Code로 작성

## 디렉터리 구조
- `01_reference/`: 공식 문서 원문 인용(`official_docs_notes.md`), 컴플라이언스 매핑(`compliance_mapping.md`), 정보보안기사 이론 ↔ K8s 접근통제 비교(`access_control_compare.md`)
- `02_lab/`: `kind` 클러스터 설정, Cilium/NetworkPolicy 매니페스트, 검증 스크립트, 실행 로그(`evidence/`), 실습 트러블슈팅 기록(`TROUBLESHOOTING.md`)
- `03_writing/`: 기술 백서 본문(`00_summary.md` ~ `06_appendix.md`) 및 Mermaid/SVG 다이어그램
- `04_build/`: HTML/PDF 포트폴리오 빌드 스크립트(`build.sh`, `cover.html`, `print.css`)

## 포트폴리오 HTML/PDF 빌드
```bash
cd 04_build
./build.sh
```
생성된 `04_build/build/portfolio.html`을 Chrome에서 열어 A4 PDF(배경 그래픽 켜기)로 저장하면 됩니다.
