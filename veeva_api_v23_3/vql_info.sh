# [파이프라인 노드] VQL_Info - Loop 안에서 객체 하나의 VQL을 메타 테이블에서 읽기
# 환경 변수: PRESTO_URL, PRESTO_USER, PRESTO_PASSWORD, SRC_SYS_CD, OBJ (= Loop 현재 항목) / 출력 변수: vql

# 1) SSL 인증서: 연결 asset에 넣은 것과 같은 내용
cat > /tmp/wxd_ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
여기에 인증서 내용을 그대로 붙여 넣기
-----END CERTIFICATE-----
PEM

# 2) 여기부터는 고치지 않음
set -eu
: "${vql_PATH:?출력 변수 vql 을 추가하세요}"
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
case "$OBJ" in *[!A-Za-z0-9_]*|"") echo "객체명 형식 오류: '$OBJ'"; exit 1;; esac

ROWS=$(query "SELECT vql
FROM raw_struct.temp.temp_tbl_meta
WHERE lower(src_sys_cd) = lower('$SRC_SYS_CD') AND lower(src_tbl) = lower('$OBJ') AND use_yn = 'Y'")
N=$(printf '%s' "$ROWS" | jq 'length')
if [ "$N" -eq 0 ]; then echo "메타에 객체가 없음: $OBJ"; exit 1; fi
if [ "$N" -gt 1 ]; then echo "메타에 객체가 ${N}건 중복: $OBJ"; exit 1; fi
VQL=$(printf '%s' "$ROWS" | jq -r '.[0][0] // empty')
if [ -z "$VQL" ]; then echo "vql 이 비어 있음: $OBJ (메타 UPDATE 확인)"; exit 1; fi
BYTES=$(printf '%s' "$VQL" | wc -c)
if [ "$BYTES" -gt 1900 ]; then echo "vql 이 ${BYTES} bytes 로 파라미터 한도(2KB)에 가까움: $OBJ"; exit 1; fi
printf '%s' "$VQL" > "$vql_PATH"
echo "$OBJ vql ${BYTES} bytes"
echo "$VQL"
