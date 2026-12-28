#!/usr/bin/env bash
# 포트폴리오 HTML/ZIP 빌드 — 03_writing/*.md 를 합쳐 04_build/build/ 에 생성
#   ./build.sh       : 합치기 → 주석 제거 → 검사 → portfolio.html
#   ./build.sh zip   : (build/$NAME.pdf 저장 후) 배포용 ZIP 조립
set -euo pipefail
cd "$(dirname "$0")"
ROOT=..
W=$ROOT/03_writing
B=build
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
CHAPTERS=(00_summary 01_problem 02_method 03_tools 04_verification 05_ops 06_appendix)
NAME="김승원_K8s_EastWest_네트워크통제_포트폴리오"
REPO="github.com/loquemedalagana/k8s-eastwest-security-portfolio"   # 표지(cover.html)의 {{REPO}} 자리에 들어간다

build_html() {
  mkdir -p "$B"
  python3 - "$W" "$T/portfolio.md" "$REPO" "${CHAPTERS[@]}" <<'PY'
import sys, re
w, out, repo, *chs = sys.argv[1:]
parts = [open("cover.html", encoding="utf-8").read().replace("{{REPO}}", repo), "\n\n"]
for i, c in enumerate(chs):
    s = open(f"{w}/{c}.md", encoding="utf-8").read()
    if i: parts.append('\n\n<div class="pagebreak"></div>\n\n')
    parts.append(s)
s = "".join(parts)
n_comments = len(re.findall(r"<!--.*?-->", s, flags=re.S))
s = re.sub(r"[ 	]*<!--.*?-->", "", s, flags=re.S)
open(out, "w", encoding="utf-8").write(s)
print(f"  합치기 {len(chs)}개 장, 주석 {n_comments}개 제거")
PY
  mkdir -p "$T/diagrams"; cp "$W"/diagrams/*.svg "$T/diagrams/"; cp print.css "$T/"
  ( cd "$T" && pandoc portfolio.md -f markdown -t html5 --self-contained       --css print.css --metadata pagetitle="Kubernetes East-West 통신 가시성 및 네트워크 통제 설계" -o portfolio.html 2>&1 | grep -v "^$" || true )
  python3 - "$T/portfolio.html" <<'PY2'
import sys, re
p = sys.argv[1]; s = open(p, encoding="utf-8").read()
s = re.sub(r"<colgroup>.*?</colgroup>\s*", "", s, flags=re.S)
def capfix(m):
    inner = re.sub(r"^(그림 \d+\.)", r"<b>\1</b>", m.group(1))
    return f'<p class="caption">{inner}</p>'
s = re.sub(r"<p><em>((?:(?!</?p[ >]).)*?)</em></p>", capfix, s, flags=re.S)
s = re.sub(r'</figure>\s*(<p class="caption">(?:(?!</p>).)*?</p>)', r'\1</figure>', s, flags=re.S)
s = re.sub(r'(<pre[^>]*>(?:(?!</pre>).)*?</pre>)\s*(<p class="caption">(?:(?!</p>).)*?</p>)', r'<div class="codecap">\1\2</div>', s, flags=re.S)
s = re.sub(r'(<h2[^>]*>)(\d+\.\d+)(\s)', r'\1<span class="secnum">\2</span>\3', s)
mh = re.search(r'<h2[^>]*>(?:<span class="secnum">)?1\.2(?:</span>)?\s', s)
if mh:
    ts = s.find('<table', mh.end()); te = s.find('</table>', ts)
    if ts != -1 and te != -1:
        body = re.sub(r'<tr>(\s*<td>[①②]</td>)', r'<tr class="pick">\1', s[ts:te])
        s = s[:ts] + body + s[te:]
s = s.replace("<p><strong>출처</strong>", '<p class="src"><b>출처</b>')
open(p, "w", encoding="utf-8").write(s)
PY2
  cp "$T/portfolio.html" "$T/portfolio.md" "$B/"
  echo "== 완료: 04_build/$B/portfolio.html ($(du -h "$B/portfolio.html" | cut -f1))"
  echo "   Chrome으로 열어 Cmd+P → PDF로 저장 (A4, 배경 그래픽 켜기) → 04_build/$B/$NAME.pdf"
}

build_zip() {
  local pdf="$B/$NAME.pdf"
  [ -f "$pdf" ] || { echo "!! $pdf 가 없습니다. 먼저 HTML을 Chrome으로 PDF 저장해 주세요."; exit 1; }
  local Z="$T/zip_root" out="$NAME.zip"
  mkdir -p "$Z"
  cp "$pdf" "$Z/"
  rsync -a --exclude '.DS_Store' --exclude 'tmp/' --exclude '*.log' "$ROOT/02_lab/" "$Z/02_lab/"
  mkdir -p "$Z/diagrams"; cp "$W"/diagrams/*.mmd "$W"/diagrams/*.svg "$Z/diagrams/"
  ( cd "$Z" && zip -qr "$T/$out" . -x '.*' )
  cp "$T/$out" "$out"
  echo "== 완료: 04_build/$out ($(du -h "$out" | cut -f1))"
}

case "${1:-html}" in
  html) build_html ;;
  zip)  build_zip ;;
  *) echo "usage: $0 [html|zip]"; exit 2 ;;
esac
