# 1. 다 - 병렬 Loop (Loop in parallel)

## 목표

메타의 테이블 목록을 차례로가 아니라 **동시에 2건씩** 적재합니다.

```
MetaTable ─▶ Loop in parallel (Parallelism = 2)
               ├ 테이블 정보 조회 ─(완료)─▶ Run DataStage job ─(실패)─▶ ETL_Fail_logging
               └            └─(실패)─▶ ParamFail_logging
```

| 구분 | 내용 |
|---|---|
| 그대로 재사용 | MetaTable, 테이블 정보 조회, Run DataStage job, 실패 기록, 링크 조건, 오류 정책 |
| 새로 확인 | ① 같은 Job 이 동시에 2번 실행되는지 ② 한 테이블 실패가 나머지를 멈추지 않는지 ③ 회차마다 파라미터가 섞이지 않는지 ④ fail_log 동시 INSERT ⑤ 전체 시간이 얼마나 줄었는지 |

Veeva 는 하지 않습니다 (모두 같은 `veeva_json` 에 씀).

## 준비

**1. 시험용 테이블 6개 정하기**

| 구분 | 개수 | 내용 | 확인하는 것 |
|---|---|---|---|
| 정상 | 4 | 작은 EAM 테이블 (LOB 없는 것) | 동시 적재 |
| 메타만 있음 | 1 | `zz_fail_meta`: 메타 행만, RAW DDL 없음 | 테이블 정보 조회 실패 → ParamFail_logging |
| DDL 만 있음 | 1 | `zz_fail_job`: 메타 행 + RAW DDL, 원천 테이블 없음 | Job 실패 → ETL_Fail_logging |

`zz_` 로 시작하면 목록 맨 끝(이름 순)에 둘이 붙어 있어 동시에 돌 가능성이 높습니다. 실패 기록 동시 INSERT 를 같이 시험할 수 있습니다.

```sql
-- 실패용 메타 2행 (src_schema 는 EAM 원천 스키마 이름으로)
INSERT INTO raw_struct.temp.temp_tbl_meta (src_sys_cd, src_schema, src_tbl, use_yn)
VALUES ('eam', 'EAM원천스키마', 'ZZ_FAIL_META', 'Y'),
       ('eam', 'EAM원천스키마', 'ZZ_FAIL_JOB', 'Y');

-- Job 실패용 RAW 테이블 (원천에는 없는 테이블)
CREATE TABLE raw_struct.eam.zz_fail_job (
    btch_id varchar, base_dt date, ld_dtm timestamp, src_sys_cd varchar,
    dummy_col varchar
) WITH (format = 'PARQUET', partitioning = ARRAY['base_dt']);

-- 시험 대상만 Y (공통 준비에서 메타 백업 먼저)
UPDATE raw_struct.temp.temp_tbl_meta
SET use_yn = CASE WHEN lower(src_tbl) IN ('정상1', '정상2', '정상3', '정상4', 'zz_fail_meta', 'zz_fail_job')
                  THEN 'Y' ELSE 'N' END
WHERE lower(src_sys_cd) = 'eam';

-- 메타 중복 확인 (0행이어야 함)
SELECT lower(src_tbl), count(*) FROM raw_struct.temp.temp_tbl_meta
WHERE lower(src_sys_cd) = 'eam' AND use_yn = 'Y' GROUP BY 1 HAVING count(*) > 1;
```

**2. 기준 시간 재기** - 기존 EAM 파이프라인(순차)으로 같은 6개를 먼저 돌리고 전체 시간을 결과 기록표에 적습니다. 병렬로 얼마나 줄었는지 비교하는 기준입니다. 지금은 테이블마다 100건만 읽으므로 시간 대부분이 Job 시작 시간이고, 병렬 2면 전체 시간이 절반 가까이로 줄어야 정상입니다.

## 노드 놓는 순서

1. **파이프라인 복사**: 프로젝트 자산에서 EAM 파이프라인 복사 → 이름 `eam_pipeline_par`. 원본은 그대로 둡니다.
2. 복사본을 엽니다. 기존 Loop in sequence 는 일단 그대로 둡니다.
3. **Loop in parallel 놓기**: 팔레트에서 Loop in parallel 을 캔버스에 놓습니다.
4. **MetaTable → Loop in parallel 링크**: 조건은 기존 MetaTable → Loop 링크와 같게 (Condition Response 완료됨).
5. **Loop in parallel 설정**: List input = MetaTable 의 목록 출력(`target_list`), **Parallelism = 2**.
6. **안쪽 노드 4개 옮기기**: 기존 Loop 안의 테이블 정보 조회, Run DataStage job, ParamFail_logging, ETL_Fail_logging 를 복사해 새 Loop 안에 붙여 넣습니다. 복사가 안 되면 같은 설정으로 새로 만듭니다.
7. **안쪽 노드 설정 다시 확인** (복사하면 다른 Loop 를 가리키거나 값이 빠질 수 있음)
   - 테이블 정보 조회: `TBL` = **새 Loop** 의 현재 항목. `PRESTO_URL`, `PRESTO_USER`, `PRESTO_PASSWORD`, `SRC_SYS_CD` 값이 그대로인지
   - Run DataStage job: 파라미터 8개가 **새 Loop 안의** 테이블 정보 조회 출력을 가리키는지, `p_base_dt` = MetaTable 의 `base_dt`
   - ParamFail_logging, ETL_Fail_logging: 스크립트를 [fail_log_retry.sh](fail_log_retry.sh) 로 교체 (인증서 칸 채움), `TBL` = 새 Loop 의 현재 항목, `ERR_MSG` = 실패한 노드의 Status message, `FAIL_STEP` 은 기존 값 그대로
8. **안쪽 링크 조건 확인**
   - 테이블 정보 조회 → Run DataStage job: 완료됨, 경고가 있는 상태로 완료됨
   - 테이블 정보 조회 → ParamFail_logging: 오류가 있는 상태로 완료됨, Failed
   - Run DataStage job → ETL_Fail_logging: 오류가 있는 상태로 완료됨, Failed
9. **오류 정책**: 테이블 정보 조회, Run DataStage job → Continue pipeline on error. Loop 노드에도 같은 설정이 있으면 Continue.
10. **기존 Loop in sequence 삭제**. 남겨 두고 MetaTable 에 연결된 채면 같은 목록을 순차·병렬 두 Loop 가 동시에 돌려 같은 RAW 테이블에 동시에 씁니다.
11. Loop 안에서 Set user variables 를 쓰고 있다면 뺍니다. 병렬에서는 회차끼리 값이 섞입니다.
12. 저장 → 실행.

## 확인

**① 같은 Job 이 동시에 돌았는지**: 파이프라인 실행 화면, 또는 Job 의 실행 이력에서 Run 의 시작·끝 시각이 2건씩 겹치는지 봅니다. Run 이 대기(Queued) 상태로 오래 있었다면 런타임 동시 실행 한도에 걸린 것입니다.

**② 회차마다 파라미터가 맞는지**: Job 실행 이력에서 Run 마다 파라미터를 열어 `src_table` 과 `tgt_tbl` 이 같은 테이블인지 봅니다. 섞이면 A 테이블 데이터가 B 테이블로 갈 수 있습니다 (컬럼 수와 타입이 맞으면 오류 없이 들어갈 수도 있음).

**③ 적재 결과** (정상 4개마다):

```sql
SELECT btch_id, ld_dtm, count(*)
FROM raw_struct.eam.정상1
WHERE base_dt = DATE '기준일'
GROUP BY 1, 2;
```

`btch_id` 가 테이블마다 다르고(Job Run 이 따로), 건수가 맞으면 정상입니다.

**④ 실패 기록 2건**:

```sql
SELECT tgt_tbl, fail_step, err_msg, fail_dtm
FROM raw_struct.temp.fail_log
WHERE base_dt = DATE '기준일' AND tgt_tbl LIKE 'zz_fail%'
ORDER BY fail_dtm;
```

실패 기록 노드 로그에 `다시 시도` 가 찍혔으면 동시 INSERT 충돌이 났다가 재시도로 들어간 것입니다.

**⑤ 전체 시간**: 결과 기록표에 적고 기준(순차)과 비교합니다.

## 결과에 따라

| 결과 | 다음 |
|---|---|
| 모두 정상 | 테이블 20개쯤으로 늘려 Parallelism 3~4 시험 → [2_마_원천별동시실행.md](2_마_원천별동시실행.md) |
| 같은 Job 의 두 번째 Run 이 거절되거나 계속 대기 | 같은 Job 동시 실행이 안 되는 환경. 마로 넘어가 **시스템끼리만** 동시에 돌림 (시스템마다 Job 이 다름). 한 시스템 안에서도 나누고 싶으면 Job 을 2개로 복사하고 목록을 반으로 나눠 순차 Loop 2개를 나란히 둠 |
| Run 이 대기(Queued) 후 차례로 실행 | 런타임 동시 실행 한도. 플랫폼 담당자에게 확인 (직접 바꾸지 않음) |
| 파라미터가 섞임 | 7번의 "새 Loop 안의 노드를 가리키는지" 다시 확인. 그래도 섞이면 병렬 Loop 사용 중단 |
| 실패 기록 5번 모두 실패 | 실패 목록을 모았다가 Loop 끝난 뒤 한 번에 INSERT 하는 방식 검토 |
| 한 테이블 실패로 Loop 전체가 멈춤 | 오류 정책(Continue) 다시 확인 |

## 정리

```sql
DELETE FROM raw_struct.temp.temp_tbl_meta WHERE lower(src_tbl) IN ('zz_fail_meta', 'zz_fail_job');
DROP TABLE raw_struct.eam.zz_fail_job;
```

그다음 공통 준비의 "되돌릴 때" SQL 로 `use_yn` 을 되돌립니다.

## 주의

- 원천 DB 접속이 동시에 Parallelism 수만큼 열립니다. 운영 DB 이므로 2부터 시작합니다.
- 실패 기록 재시도는 드물게 같은 행이 두 번 들어갈 수 있습니다 (첫 INSERT 는 됐는데 응답만 실패한 경우). 실패 내역을 볼 때 중복은 무시해도 됩니다.
- 빈자리가 나는 즉시 다음 테이블이 들어가는지는 문서에 없습니다. 전체 적재로 넘어가 테이블 크기 차이가 커지면, 큰 테이블을 목록 앞에 두는 게 유리합니다 (지금 목록은 이름 순).
