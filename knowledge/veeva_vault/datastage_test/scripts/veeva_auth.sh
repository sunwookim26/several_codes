# [파이프라인 노드] Veeva_Auth - Vault 로그인 1회, sessionId를 출력 변수 sid 로 넘김
# 환경 변수: VEEVA_HOST, VEEVA_USER, VEEVA_PASSWORD, (선택) VEEVA_API_VER / 출력 변수: sid
# VEEVA_HOST 는 https:// 없이 호스트만 (예: xxx.veevavault.com)

set -eu
: "${sid_PATH:?출력 변수 sid 를 추가하세요}"
VEEVA_API_VER="${VEEVA_API_VER:-v23.3}"
for v in VEEVA_HOST VEEVA_USER VEEVA_PASSWORD; do
  if [ -z "${!v:-}" ]; then echo "환경 변수 $v 가 비어 있음"; exit 1; fi
done
PW="$VEEVA_PASSWORD"
if [ -f "$PW" ]; then PW=$(cat "$PW"); fi

RESP=$(curl -sS --max-time 30 -X POST "https://${VEEVA_HOST}/api/${VEEVA_API_VER}/auth" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -H 'Accept: application/json' \
  --data-urlencode "username=${VEEVA_USER}" \
  --data-urlencode "password=${PW}" 2>/tmp/veeva_err) || { echo "요청 실패: $(cat /tmp/veeva_err)"; exit 1; }

if ! printf '%s' "$RESP" | jq -e 'type == "object"' >/dev/null 2>&1; then
  echo "응답이 JSON이 아님: $(printf '%s' "$RESP" | head -c 200 | tr '\n' ' ')"; exit 1
fi
STATUS=$(printf '%s' "$RESP" | jq -r '.responseStatus // empty')
if [ "$STATUS" != "SUCCESS" ]; then
  echo "인증 실패:"
  printf '%s' "$RESP" | jq -c '{responseStatus, errors}'
  exit 1
fi

SID=$(printf '%s' "$RESP" | jq -r '.sessionId')
printf '%s' "$SID" > "$sid_PATH"
echo "인증 성공 (sessionId 앞 6자리: ${SID:0:6}...)"
