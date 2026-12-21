# Veeva Vault 인증(auth) 시험 - 값 직접 입력 버전 (시험용)
# 파이프라인 "Run Bash script" 노드에 붙여넣고 아래 4줄만 고쳐서 실행
# 시험이 끝나면 노드에서 비밀번호를 지울 것. 이 파일에 실제 값을 넣어 repo에 올리지 말 것

VEEVA_HOST='여기에_Vault주소'          # 예: xxx.veevavault.com (https:// 없이)
VEEVA_API_VER='v23.3'
VEEVA_USER='여기에_아이디'
VEEVA_PASSWORD='여기에_비밀번호'      # 작은따옴표 안에 그대로. 비밀번호에 ' 가 있으면 '"'"' 로 바꿔 씀

# 프록시를 써야 하면 아래 두 줄 맨 앞의 # 을 지우고 주소:포트를 넣음 (없으면 그대로 둠)
# export HTTPS_PROXY='http://프록시주소:포트'
# export HTTP_PROXY='http://프록시주소:포트'

VEEVA_API_VER="${VEEVA_API_VER:-v23.3}"
for v in VEEVA_HOST VEEVA_USER VEEVA_PASSWORD; do
  if [ -z "${!v:-}" ]; then echo "환경 변수 $v 가 비어 있음"; exit 1; fi
done

echo "== 1. 네트워크 확인 =="
if env | grep -qiE '^(https?|no|all)_proxy='; then
  env | grep -iE '^(https?|no|all)_proxy=' | sed -E 's#//[^@/]*@#//***@#'
else
  echo "프록시 환경 변수 없음"
fi
CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "https://${VEEVA_HOST}/api" 2>/tmp/veeva_err)
if [ "$CODE" = "000" ]; then
  echo "연결 실패: $(cat /tmp/veeva_err)"
  echo "→ 클러스터에서 외부로 나가는 길(방화벽/프록시) 확인 필요"
  exit 1
fi
echo "연결 성공 (HTTP $CODE)"

echo "== 2. 인증 =="
RESP=$(curl -sS --max-time 30 -X POST "https://${VEEVA_HOST}/api/${VEEVA_API_VER}/auth" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -H 'Accept: application/json' \
  --data-urlencode "username=${VEEVA_USER}" \
  --data-urlencode "password=${VEEVA_PASSWORD}" 2>/tmp/veeva_err)
if [ -z "$RESP" ]; then echo "요청 실패: $(cat /tmp/veeva_err)"; exit 1; fi

STATUS=$(printf '%s' "$RESP" | jq -r '.responseStatus // empty' 2>/dev/null)
if [ "$STATUS" = "SUCCESS" ]; then
  SID=$(printf '%s' "$RESP" | jq -r '.sessionId')
  echo "인증 성공 (sessionId 앞 6자리: ${SID:0:6}...)"
  printf '%s' "$RESP" | jq -c '{userId, vaultId}'
  if [ -n "${session_id_PATH:-}" ]; then printf '%s' "$SID" > "$session_id_PATH"; fi
else
  echo "인증 실패:"
  printf '%s' "$RESP" | jq -c '{responseStatus, errors}' 2>/dev/null || printf '%s\n' "$RESP" | head -c 500
  exit 1
fi
