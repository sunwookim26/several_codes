# Veeva Vault 객체 1개 시험: 인증 → Meta 조회 → VQL 생성 → VQL 호출 → 결과 확인
# 파이프라인 "Run Bash script" 노드에 붙여넣고 맨 위 값만 고쳐서 실행 (시험용, 적재는 하지 않음)
# 시험이 끝나면 노드에서 비밀번호를 지울 것. 실제 값을 넣은 파일을 repo에 올리지 말 것

VEEVA_HOST='여기에_Vault주소'          # 예: xxx.veevavault.com (https:// 없이)
VEEVA_API_VER='v23.3'
VEEVA_USER='여기에_아이디'
VEEVA_PASSWORD='여기에_비밀번호'      # 비밀번호에 ' 가 있으면 '"'"' 로 바꿔 씀
OBJECT='여기에_객체이름'               # 예: product__v (Veeva 객체 name)
ROWS=10                                # VQL로 가져올 건수 (첫 페이지만 확인)

# (선택) Iceberg 컬럼 순서로 VQL 만들기. 비워 두면 Veeva Meta의 필드 순서로 만듦
PRESTO_URL=''                          # 예: https://Presto엔진주소
PRESTO_USER=''                         # 예: ibmlhapikey_로그인아이디
PRESTO_PASSWORD=''                     # API 키 (시험 후 지울 것)
ICEBERG_TABLE=''                       # 예: raw_struct.equis.product__v
# PRESTO_URL 을 쓰면 아래 인증서도 연결 asset에 넣은 것과 같은 내용으로 바꿈
PRESTO_CERT='-----BEGIN CERTIFICATE-----
여기에 인증서 내용
-----END CERTIFICATE-----'

# 프록시가 필요하면 # 을 지우고 주소:포트 입력
# export HTTPS_PROXY='http://프록시주소:포트'

# ---------------- 여기부터는 고치지 않음 ----------------
set -u
V="https://${VEEVA_HOST}/api/${VEEVA_API_VER}"
MGMT='["btch_id","base_dt","ld_dtm","src_sys_cd"]'
fail() { echo "실패: $*"; exit 1; }

echo "== 1. 인증 =="
RESP=$(curl -sS --max-time 30 -X POST "$V/auth" \
  -H 'Content-Type: application/x-www-form-urlencoded' -H 'Accept: application/json' \
  --data-urlencode "username=${VEEVA_USER}" --data-urlencode "password=${VEEVA_PASSWORD}" 2>&1) \
  || fail "연결 실패: $RESP"
[ "$(printf '%s' "$RESP" | jq -r '.responseStatus // empty' 2>/dev/null)" = "SUCCESS" ] \
  || fail "인증 $(printf '%s' "$RESP" | jq -c '{responseStatus, errors}' 2>/dev/null || printf '%s' "$RESP" | head -c 300)"
SID=$(printf '%s' "$RESP" | jq -r '.sessionId')
echo "인증 성공 (sessionId ${SID:0:6}..., vaultId $(printf '%s' "$RESP" | jq -r '.vaultId'))"

echo "== 2. Meta 조회: $OBJECT =="
META=$(curl -sS --max-time 60 -H "Authorization: $SID" -H 'Accept: application/json' \
  "$V/metadata/vobjects/$OBJECT" 2>&1) || fail "Meta 호출 실패: $META"
[ "$(printf '%s' "$META" | jq -r '.responseStatus // empty' 2>/dev/null)" = "SUCCESS" ] \
  || fail "Meta $(printf '%s' "$META" | jq -c '{responseStatus, errors}' 2>/dev/null || printf '%s' "$META" | head -c 300)"
# 필드: 이름, 타입, 활성 여부 (status 배열에 active__v 가 있으면 활성)
FIELDS=$(printf '%s' "$META" | jq -c '[.object.fields[] | {name, type,
          active: ((.status // ["active__v"]) | index("active__v") != null)}]')
ACTIVE=$(printf '%s' "$FIELDS" | jq -c '[.[] | select(.active) | .name]')
INACTIVE=$(printf '%s' "$FIELDS" | jq -c '[.[] | select(.active | not) | .name]')
echo "필드 전체 $(printf '%s' "$FIELDS" | jq length)개 / 활성 $(printf '%s' "$ACTIVE" | jq length)개 / 비활성 $(printf '%s' "$INACTIVE" | jq length)개"
[ "$(printf '%s' "$INACTIVE" | jq length)" -gt 0 ] && echo "비활성 필드: $(printf '%s' "$INACTIVE" | jq -r 'join(", ")')"
echo "필드 타입별 개수: $(printf '%s' "$FIELDS" | jq -c 'group_by(.type) | map({(.[0].type): length}) | add')"

echo "== 3. VQL 생성 =="
if [ -n "$PRESTO_URL" ]; then
  printf '%s\n' "$PRESTO_CERT" > /tmp/wxd_ca.pem
  case "$ICEBERG_TABLE" in *.*.*) ;; *) fail "ICEBERG_TABLE 은 카탈로그.스키마.테이블 형식";; esac
  CAT=${ICEBERG_TABLE%%.*}; REST=${ICEBERG_TABLE#*.}; SCH=${REST%%.*}; TBL=${REST#*.}
  ESC=$(printf '%s' "$PRESTO_USER:$PRESTO_PASSWORD" | sed 's/[\\"]/\\&/g')
  pcall() { printf 'user = "%s"\n' "$ESC" | curl -sS -f --max-time 60 --cacert /tmp/wxd_ca.pem -K - \
            -H "X-Presto-User: $PRESTO_USER" "$@"; }
  SQL="SELECT column_name FROM $CAT.information_schema.columns
       WHERE table_schema = '$SCH' AND table_name = '$TBL' ORDER BY ordinal_position"
  R=$(pcall -X POST --data-binary "$SQL" "${PRESTO_URL%/}/v1/statement") || fail "Presto 호출 실패"
  ICOLS='[]'
  while :; do
    printf '%s' "$R" | jq -e 'type == "object"' >/dev/null 2>&1 || fail "Presto 응답이 JSON이 아님: $(printf '%s' "$R" | head -c 200)"
    E=$(printf '%s' "$R" | jq -r '.error.message // empty'); [ -n "$E" ] && fail "Presto 오류: $E"
    ICOLS=$(printf '%s' "$R" | jq -c --argjson a "$ICOLS" '$a + [(.data // [])[] | .[0]]')
    N=$(printf '%s' "$R" | jq -r '.nextUri // empty'); [ -z "$N" ] && break
    R=$(pcall "$N") || fail "Presto 호출 실패"
  done
  ICOLS=$(printf '%s' "$ICOLS" | jq -c --argjson m "$MGMT" '[.[] | select(. as $c | $m | index($c) | not)]')
  [ "$(printf '%s' "$ICOLS" | jq length)" -gt 0 ] || fail "Iceberg에 $ICEBERG_TABLE 이 없거나 컬럼이 없음"
  echo "기준: Iceberg 컬럼 순서 ($(printf '%s' "$ICOLS" | jq length)개, 관리 컬럼 제외)"
  ALLV=$(printf '%s' "$FIELDS" | jq -c '[.[] | .name]')
  SEL=$(jq -nc --argjson i "$ICOLS" --argjson a "$ACTIVE" '[$i[] | select(. as $c | $a | index($c))]')
  echo "Iceberg에는 있는데 Veeva에 없음 (NULL로 적재될 컬럼): $(jq -nr --argjson i "$ICOLS" --argjson v "$ALLV" '[$i[] | select(. as $c | $v | index($c) | not)] | join(", ") | if . == "" then "없음" else . end')"
  echo "Iceberg에는 있는데 Veeva에서 비활성 (VQL에서 제외): $(jq -nr --argjson i "$ICOLS" --argjson x "$INACTIVE" '[$i[] | select(. as $c | $x | index($c))] | join(", ") | if . == "" then "없음" else . end')"
  echo "Veeva 활성인데 Iceberg에 없음 (DDL 추가 검토): $(jq -nr --argjson i "$ICOLS" --argjson a "$ACTIVE" '[$a[] | select(. as $c | $i | index($c) | not)] | join(", ") | if . == "" then "없음" else . end')"
else
  echo "기준: Veeva Meta 활성 필드 순서 (Iceberg 비교 안 함)"
  SEL="$ACTIVE"
fi
[ "$(printf '%s' "$SEL" | jq length)" -gt 0 ] || fail "VQL에 넣을 필드가 없음"
VQL="SELECT $(printf '%s' "$SEL" | jq -r 'join(", ")') FROM $OBJECT PAGESIZE $ROWS"
echo "VQL 필드 $(printf '%s' "$SEL" | jq length)개, 길이 ${#VQL}자 (최대 50,000자)"
echo "VQL: ${VQL:0:400}$([ ${#VQL} -gt 400 ] && echo ' ...')"

echo "== 4. VQL 호출 =="
Q=$(curl -sS --max-time 120 -X POST "$V/query" -H "Authorization: $SID" -H 'Accept: application/json' \
  -H 'Content-Type: application/x-www-form-urlencoded' --data-urlencode "q=$VQL" 2>&1) || fail "VQL 호출 실패: $Q"
[ "$(printf '%s' "$Q" | jq -r '.responseStatus // empty' 2>/dev/null)" = "SUCCESS" ] \
  || fail "VQL $(printf '%s' "$Q" | jq -c '{responseStatus, errors}' 2>/dev/null || printf '%s' "$Q" | head -c 300)"
printf '%s' "$Q" | jq -r '.responseDetails | "전체 \(.total)건, 이번 페이지 \(.size)건, pagesize \(.pagesize), 다음 페이지 \(if .next_page then "있음" else "없음" end)"'

echo "== 5. 결과 확인 =="
echo "응답 레코드에 없는 필드 (요청했는데 안 온 것): $(printf '%s' "$Q" | jq -r --argjson s "$SEL" \
  '(.data[0] // {} | keys) as $k | [$s[] | select(. as $c | $k | index($c) | not)] | join(", ") | if . == "" then "없음" else . end')"
echo "첫 레코드 (값은 앞 60자까지):"
printf '%s' "$Q" | jq -r --argjson s "$SEL" '(.data[0] // {}) as $r | $s[] | "  \(.) = \($r[.] | tostring | .[0:60])"'
