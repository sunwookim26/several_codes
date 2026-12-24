# 1. 다 - 병렬 Loop (Loop in parallel)

## 목표

메타의 테이블 목록을 차례로가 아니라 **동시에 2건씩** 적재합니다.

```
MetaTable → Loop in parallel (Parallelism = 2) { 테이블 정보 조회 → Run DataStage job } 
                                                   └ 실패 → 실패 기록
```

확인할 것:

1. 실제로 Job Run 2건이 동시에 도는지
2. 한 테이블이 실패해도 나머지 테이블은 계속 도는지
3. 실패 기록(`fail_log`)이 동시에 들어갈 때 충돌하지 않는지

## 대상

- EAM 또는 LIMS 파이프라인 (테이블마다 대상 RAW 테이블이 다름)
- **Veeva 는 하지 않음** (모두 같은 `veeva_json` 에 씀)

## 할 일

- [ ] 1. 기존 파이프라인 복사 (예: `eam_pipeline_par`). 원본은 그대로 둠
- [ ] 2. 메타에서 시험할 테이블만 `use_yn = 'Y'`
  - 정상 테이블 4개 (크기가 비슷한 작은 테이블)
  - 실패용 테이블 2개 (RAW DDL 이 없는 이름, 예: `zz_fail_test1`, `zz_fail_test2`)
  - 바꾸기 전에 지금 `Y` 인 목록을 따로 저장해 둠
- [ ] 3. Loop 노드를 Loop in parallel 로
  - Loop 종류를 바꿀 수 없으면 Loop in parallel 노드를 새로 놓고 안쪽 노드를 옮기거나 다시 만듦
  - List input = MetaTable 의 목록 출력 (지금과 같음)
  - **Parallelism = 2**
  - 새 노드면 Node ID 가 바뀌므로, 안쪽 노드에서 Loop 항목을 가리키는 값(테이블 정보 조회의 `TBL`, 실패 기록의 `TBL` 등)을 다시 선택
- [ ] 4. 안쪽 노드의 오류 정책 확인: 테이블 정보 조회, Run DataStage job 모두 "Continue pipeline on error"
- [ ] 5. 실패 기록 노드를 [fail_log_retry.sh](fail_log_retry.sh) 로 교체 (맨 위 인증서 칸만 채움)
  - 동시에 INSERT 하다 충돌하면 잠깐 쉬고 최대 5번 다시 시도
- [ ] 6. 실행

## 확인

**동시에 돌았는지**: 파이프라인 실행 화면에서 Job Run 들의 시작·끝 시각이 2건씩 겹치는지 봅니다. Job 목록의 실행 이력에서도 확인할 수 있습니다.

**적재 결과**:

```sql
-- 정상 테이블마다
SELECT count(*) FROM raw_struct.eam.테이블명 WHERE base_dt = DATE '기준일';

-- 실패 기록 2건 (zz_fail_test1, zz_fail_test2)
SELECT tgt_tbl, fail_step, err_msg, fail_dtm
FROM raw_struct.temp.fail_log
WHERE base_dt = DATE '기준일'
ORDER BY fail_dtm DESC;
```

**테이블마다 commit 이 따로 생겼는지** (적재 Run 하나당 append 1개):

```sql
SELECT committed_at, snapshot_id, operation
FROM raw_struct.eam."테이블명$snapshots"
ORDER BY committed_at DESC;
```

## 결과에 따라

| 결과 | 다음 |
|---|---|
| 동시에 돌고, 실패 2건이 모두 기록됨 | Parallelism 을 3~4로 올려 다시 시험 → [2_마_원천별동시실행.md](2_마_원천별동시실행.md) |
| 동시에 돌지 않음 (하나씩 실행) | Loop 노드 설정과 Runtime 의 동시 실행 제한 확인. 안 되면 순차 유지 |
| 실패 기록 로그에 재시도가 찍힘 | 충돌은 났지만 재시도로 해결됨. 그대로 사용 |
| 실패 기록이 5번 모두 실패 | 실패 기록 노드만 순차로 돌릴 방법 필요 (예: 실패 목록을 모았다가 Loop 끝난 뒤 한 번에 INSERT) |
| 한 테이블 실패로 Loop 전체가 멈춤 | 오류 정책(Continue) 다시 확인 |

## 주의

- 원천 DB 접속이 동시에 Parallelism 수만큼 열립니다. 운영 DB 이므로 처음에는 2로 시작합니다.
- 큰 테이블과 작은 테이블을 섞으면 큰 테이블이 도는 동안 빈자리에 작은 테이블이 들어가는지도 같이 봅니다 (빈자리가 나는 즉시 다음 항목이 들어가는지는 문서에 없음).
- 같은 테이블이 메타에 두 번 있으면 같은 RAW 테이블에 동시에 쓰게 됩니다. 테이블 정보 조회 스크립트의 중복 확인이 걸러 주지만, 시험 전에 메타 중복을 한 번 봅니다.

```sql
SELECT lower(src_tbl), count(*) FROM raw_struct.temp.temp_tbl_meta
WHERE use_yn = 'Y' GROUP BY 1 HAVING count(*) > 1;
```
