# [파이프라인 노드] Expand - veeva_json 응답(모든 페이지 SUCCESS)을 펼쳐 RAW 객체 테이블에 적재 (Loop 안, ETL 다음)
# veeva_json 에 page_no 컬럼이 있어야 함 (04_VQL_페이징.md 0-1)
# 환경 변수: PRESTO_URL, PRESTO_USER, PRESTO_PASSWORD, SRC_SYS_CD, OBJ (= Loop 현재 항목), BASE_DT (= MetaTable base_dt)
#            (선택) TGT_SCHEMA (기본: SRC_SYS_CD 를 소문자로), BTCH_ID (기본 pipeline)
# 출력 변수: 없음 (실패하면 exit 1)

# 1) SSL 인증서: 연결 asset에 넣은 것과 같은 내용
cat > /tmp/wxd_ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
여기에 인증서 내용을 그대로 붙여 넣기
-----END CERTIFICATE-----
PEM

# 2) 여기부터는 고치지 않음
set -eu
CAT=raw_struct
TMP_TBL="$CAT.temp.veeva_json"
TGT_SCHEMA="${TGT_SCHEMA:-$(printf '%s' "$SRC_SYS_CD" | tr 'A-Z' 'a-z')}"
BTCH_ID="${BTCH_ID:-pipeline}"
PW="$PRESTO_PASSWORD"
if [ -f "$PW" ]; then PW=$(cat "$PW"); fi
ESC=$(printf '%s' "$PRESTO_USER:$PW" | sed 's/[\\"]/\\&/g')
call() {
  printf 'user = "%s"\n' "$ESC" | curl -sS -f --max-time 300 \
    --cacert /tmp/wxd_ca.pem -K - -H "X-Presto-User: $PRESTO_USER" "$@"
}
query() {   # $1 = SQL, 결과 행을 JSON 배열로 출력
  local res next err rows='[]'
  res=$(call -X POST --data-binary "$1" "${PRESTO_URL%/}/v1/statement") || { echo "Presto 호출 실패" >&2; return 1; }
  while true; do
    if ! printf '%s' "$res" | jq -e 'type == "object"' >/dev/null 2>&1; then
      echo "Presto 응답이 JSON이 아님 (PRESTO_URL이 Presto 엔진 주소인지 확인): $(printf '%s' "$res" | head -c 200 | tr '\n' ' ')" >&2
      return 1
    fi
    err=$(printf '%s' "$res" | jq -r '.error.message // empty')
    if [ -n "$err" ]; then echo "Presto 오류: $err" >&2; return 1; fi
    rows=$(printf '%s' "$res" | jq -c --argjson r "$rows" '$r + (.data // [])')
    next=$(printf '%s' "$res" | jq -r '.nextUri // empty')
    if [ -z "$next" ]; then break; fi
    sleep 0.5
    res=$(call "$next") || { echo "Presto 호출 실패" >&2; return 1; }
  done
  printf '%s' "$rows"
}
chk() { case "$2" in *[!A-Za-z0-9_]*|"") echo "$1 형식 오류: '$2'"; exit 1;; esac; }
chk SRC_SYS_CD "$SRC_SYS_CD"; chk OBJ "$OBJ"; chk TGT_SCHEMA "$TGT_SCHEMA"
case "$BTCH_ID" in *[!A-Za-z0-9_.:-]*|"") echo "BTCH_ID 형식 오류: '$BTCH_ID'"; exit 1;; esac
if ! printf '%s' "$BASE_DT" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'; then echo "BASE_DT 형식 오류(yyyy-mm-dd): '$BASE_DT'"; exit 1; fi
OBJ=$(printf '%s' "$OBJ" | tr 'A-Z' 'a-z')
LD_DTM=$(TZ=KST-9 date '+%Y-%m-%d %H:%M:%S')

# 3) 응답 확인: 해당 객체·날짜의 모든 페이지가 SUCCESS 이고, 건수 합계가 total 과 같은지
R=$(query "SELECT page_no,
       json_extract_scalar(resp, '\$.responseStatus'),
       json_array_length(json_extract(resp, '\$.data')),
       json_extract_scalar(resp, '\$.responseDetails.total'),
       json_format(json_extract(resp, '\$.errors'))
FROM $TMP_TBL
WHERE base_dt = '$BASE_DT' AND lower(object_name) = '$OBJ'
ORDER BY page_no")
N=$(printf '%s' "$R" | jq 'length')
if [ "$N" -eq 0 ]; then echo "veeva_json 에 응답 없음: $OBJ ($BASE_DT) - ETL 실행 결과 확인"; exit 1; fi
BAD=$(printf '%s' "$R" | jq -r '[.[] | select(.[1] != "SUCCESS")] | length')
if [ "$BAD" -gt 0 ]; then
  echo "SUCCESS 아닌 페이지 ${BAD}개: $OBJ"
  printf '%s' "$R" | jq -r '.[] | select(.[1] != "SUCCESS") | "  page_no=\(.[0]) status=\(.[1]) errors=\(.[4])"'
  exit 1
fi
DUP=$(printf '%s' "$R" | jq '[.[][0]] | length - (unique | length)')
if [ "$DUP" -gt 0 ]; then echo "page_no 중복 ${DUP}개: $OBJ (같은 페이지가 반복 저장됨)"; exit 1; fi
ROWS_IN=$(printf '%s' "$R" | jq '[.[][2] // 0] | add')
TOTAL=$(printf '%s' "$R" | jq -r '.[0][3] // empty')
echo "$OBJ 응답 SUCCESS, 페이지 ${N}개, 레코드 ${ROWS_IN}건 (total=${TOTAL:-없음})"
if [ -n "$TOTAL" ] && [ "$TOTAL" != "$ROWS_IN" ]; then
  echo "페이지 합계와 total 불일치: 합계 $ROWS_IN / total $TOTAL (페이지 반복이 끝까지 안 됐거나 중복)"; exit 1
fi

# 4) RAW 컬럼 순서 (관리 컬럼 4개 제외)
C=$(query "SELECT column_name FROM $CAT.information_schema.columns
WHERE table_schema = '$TGT_SCHEMA' AND table_name = '$OBJ'
  AND column_name NOT IN ('btch_id', 'base_dt', 'ld_dtm', 'src_sys_cd')
ORDER BY ordinal_position")
NC=$(printf '%s' "$C" | jq 'length')
if [ "$NC" -eq 0 ]; then echo "RAW 테이블이 없거나 컬럼이 없음: $CAT.$TGT_SCHEMA.$OBJ"; exit 1; fi
COLS=$(printf '%s' "$C" | jq -r '[.[][0] | "    COALESCE(json_extract_scalar(r, '"'"'$[\"" + . + "\"]'"'"'), NULLIF(json_format(json_extract(r, '"'"'$[\"" + . + "\"]'"'"')), '"'"'null'"'"'))"] | join(",\n")')

# 5) 같은 base_dt 삭제 후 적재
query "DELETE FROM $CAT.$TGT_SCHEMA.$OBJ WHERE base_dt = DATE '$BASE_DT'" >/dev/null
echo "삭제 완료: $CAT.$TGT_SCHEMA.$OBJ base_dt=$BASE_DT"
SQL="INSERT INTO $CAT.$TGT_SCHEMA.$OBJ
SELECT '$BTCH_ID', DATE '$BASE_DT', TIMESTAMP '$LD_DTM', '$SRC_SYS_CD',
$COLS
FROM $TMP_TBL j
CROSS JOIN UNNEST(CAST(json_extract(j.resp, '\$.data') AS array(json))) AS t(r)
WHERE j.base_dt = '$BASE_DT' AND lower(j.object_name) = '$OBJ'"
query "$SQL" >/dev/null

# 6) 건수 확인
CNT=$(query "SELECT count(*) FROM $CAT.$TGT_SCHEMA.$OBJ WHERE base_dt = DATE '$BASE_DT'" | jq -r '.[0][0]')
echo "적재 완료: $CAT.$TGT_SCHEMA.$OBJ ${CNT}건 (응답 ${ROWS_IN}건, 컬럼 ${NC}개)"
if [ "$CNT" != "$ROWS_IN" ]; then echo "건수 불일치: 적재 $CNT / 응답 $ROWS_IN"; exit 1; fi
