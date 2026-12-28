# [파이프라인 노드] Branch - job_key 로 갈라지는 자리 (Loop 안, 테이블 정보 조회 다음)
# 링크 조건은 바로 앞 노드의 출력만 비교할 수 있어서, 테이블 정보 조회의 job_key 를 이 노드가 다시 출력한다.
# 환경 변수: JOB_KEY (= 테이블 정보 조회의 job_key 출력), (선택) JOB_KEYS (허용 목록, 기본 std,lob)
# 출력 변수: job_key (String) → 다음 링크의 Simple condition 에서 비교
# 알 수 없는 값이면 실패(exit 1) → Failed 링크로 실패 기록

set -eu
: "${job_key_PATH:?출력 변수 job_key 를 추가하세요}"
K=$(printf '%s' "${JOB_KEY:-}" | tr 'A-Z' 'a-z' | tr -d ' \r\n')
if [ -z "$K" ]; then echo "job_key 가 비어 있음 (테이블 정보 조회의 job_key 출력 연결 확인)"; exit 1; fi
case ",${JOB_KEYS:-std,lob}," in
  *",$K,"*) ;;
  *) echo "알 수 없는 job_key: '$K' (허용: ${JOB_KEYS:-std,lob})"; exit 1 ;;
esac
printf '%s' "$K" > "$job_key_PATH"
echo "job_key=$K"
