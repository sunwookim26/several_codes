# [파이프라인 노드] 테이블 하나의 정보 읽기 + job_key (Loop 안) - 분기(라)용
# 기존 테이블 정보 조회 스크립트에 job_key 출력만 더한 것. 메타에 job_key 컬럼이 있어야 함 (3_라_분기.md 준비 1)
# 환경 변수: PRESTO_URL, PRESTO_USER, PRESTO_PASSWORD, SRC_SYS_CD, TBL(= Loop의 item)
#           COL_QUOTE(선택): 비움 = col1, col2 (Db2) / bracket = [col1], [col2] (MS SQL)
#           JOB_KEYS(선택): 허용하는 job_key 목록, 기본 std,lob
# 출력 변수: src_table, tgt_schema, tgt_tbl, where_cond, col_list, ld_dtm, job_key
#           job_key 는 메타 값 (비어 있으면 std). 모든 확인이 끝난 뒤 마지막에 씀

# 1) SSL 인증서: 연결 asset에 넣은 것과 같은 내용
cat > /tmp/wxd_ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
여기에 인증서 내용을 그대로 붙여 넣기
-----END CERTIFICATE-----
PEM

# 2) 여기부터는 고치지 않음
set -eu
for v in src_table tgt_schema tgt_tbl where_cond col_list ld_dtm job_key; do
  p="${v}_PATH"; if [ -z "${!p:-}" ]; then echo "출력 변수 $v 를 추가하세요"; exit 1; fi
done
PW="$PRESTO_PASSWORD"
if [ -f "$PW" ]; then PW=$(cat "$PW"); fi
ESC=$(printf '%s' "$PRESTO_USER:$PW" | sed 's/[\\"]/\\&/g')
call() {
  printf 'user = "%s"\n' "$ESC" | curl -sS -f --max-time 60 \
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
    res=$(call "$next") || { echo "Presto 호출 실패" >&2; return 1; }
  done
  printf '%s' "$rows"
}
case "$SRC_SYS_CD" in *[!A-Za-z0-9_]*|"") echo "SRC_SYS_CD 형식 오류: '$SRC_SYS_CD'"; exit 1;; esac

TBL=$(printf '%s' "$TBL" | jq -r '(fromjson? // .) | if type == "array" then .[0] else . end' 2>/dev/null || printf '%s' "$TBL")
case "$TBL" in *[!a-z0-9_]*|"") echo "테이블 이름 형식 오류: '$TBL'"; exit 1;; esac
ROWS=$(query "SELECT m.src_schema || '.' || m.src_tbl,
       lower(m.src_sys_cd),
       lower(m.src_tbl),
       coalesce(nullif(trim(m.where_cond), ''), '1=1'),
       array_join(array_agg(c.column_name ORDER BY c.ordinal_position)
                  FILTER (WHERE c.column_name NOT IN ('btch_id', 'base_dt', 'ld_dtm', 'src_sys_cd')), ', '),
       lower(coalesce(nullif(trim(m.job_key), ''), 'std'))
FROM raw_struct.temp.temp_tbl_meta m
LEFT JOIN raw_struct.information_schema.columns c
  ON c.table_schema = lower(m.src_sys_cd)
 AND c.table_name = lower(m.src_tbl)
WHERE lower(m.src_sys_cd) = lower('$SRC_SYS_CD')
  AND lower(m.src_tbl) = '$TBL'
GROUP BY 1, 2, 3, 4, 6")
N=$(printf '%s' "$ROWS" | jq 'length')
if [ "$N" -ne 1 ]; then echo "메타 테이블에 '$TBL' 행이 ${N}개 (1개여야 함)"; exit 1; fi
COLS=$(printf '%s' "$ROWS" | jq -r '.[0][4] // ""')
if [ -z "$COLS" ]; then echo "Iceberg에 raw_struct.$(printf '%s' "$ROWS" | jq -r '.[0][1]').$TBL 테이블이 없음 (DDL 먼저 실행)"; exit 1; fi
JOB_KEY=$(printf '%s' "$ROWS" | jq -r '.[0][5] // "std"')
case ",${JOB_KEYS:-std,lob}," in *",$JOB_KEY,"*) ;; *) echo "알 수 없는 job_key: '$JOB_KEY' (허용: ${JOB_KEYS:-std,lob})"; exit 1;; esac
case "${COL_QUOTE:-}" in
  bracket) COLS=$(printf '%s' "$COLS" | sed -E 's/([^, ]+)/[\1]/g') ;;
  "") ;;
  *) echo "COL_QUOTE 값 오류: '$COL_QUOTE' (비움 또는 bracket)"; exit 1 ;;
esac
printf '%s' "$ROWS" | jq -j '.[0][0]' > "$src_table_PATH"
printf '%s' "$ROWS" | jq -j '.[0][1]' > "$tgt_schema_PATH"
printf '%s' "$ROWS" | jq -j '.[0][2]' > "$tgt_tbl_PATH"
printf '%s' "$ROWS" | jq -j '.[0][3]' > "$where_cond_PATH"
printf '%s' "$COLS" > "$col_list_PATH"
TZ=KST-9 date '+%Y-%m-%d %H:%M:%S' | tr -d '\n' > "$ld_dtm_PATH"   # 적재 시각 (한국 시각)
printf '%s' "$JOB_KEY" > "$job_key_PATH"
BYTES=$(printf '%s' "$COLS" | wc -c)
echo "src_table=$(cat "$src_table_PATH") tgt=raw_struct.$(cat "$tgt_schema_PATH").$(cat "$tgt_tbl_PATH") where=$(cat "$where_cond_PATH")"
echo "col_list ${BYTES} bytes, ld_dtm=$(cat "$ld_dtm_PATH"), job_key=$JOB_KEY"
if [ "$BYTES" -gt 2000 ]; then echo "경고: col_list가 2KB를 넘음. 파라미터 크기 제한에 걸릴 수 있음"; fi
