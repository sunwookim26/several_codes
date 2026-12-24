# DataStage 파이프라인 확장 할 일

지금 확인된 구조(메타 조회 → Loop in sequence → 테이블마다 Job)에서 하나씩 더해 가는 순서입니다.
한 단계가 확인되면 다음 단계로 넘어갑니다.

| 순서 | 문서 | 하는 일 | 대상 |
|---|---|---|---|
| 0 | 이 문서의 "공통 준비" | 메타 백업, 기준 시간 측정, 스케줄 확인 | - |
| 1 | [1_다_병렬Loop.md](1_다_병렬Loop.md) | Loop in sequence → Loop in parallel, 같은 Job 을 동시에 2건 | EAM 파이프라인 복사본 |
| 2 | [2_마_원천별동시실행.md](2_마_원천별동시실행.md) | 파이프라인 1개에 시스템별 Loop 를 나란히 두고 시스템끼리 동시에 | EAM + LIMS1 + LIMS2 |
| 3 | [3_라_분기.md](3_라_분기.md) | 한 Loop 안에서 테이블마다 다른 Job (예: LOB 테이블만 Array size 1 Job) | EAM 파이프라인 복사본 |

다 · 마 · 라는 **Job 을 어떻게 부를지**(Pipeline)이고, 아래는 **Job 안에서 어떻게 읽을지**(ETL)입니다. 별개라서 지금 순차 Loop 에 먼저 넣을 수 있습니다.

| 문서 | 하는 일 | 대상 |
|---|---|---|
| [4_분할읽기.md](4_분할읽기.md) | `TOP 100` 을 뺀 전체 적재 → 큰 테이블 나눠 읽기 → 다 · 마 · 라와 합치기 | LIMS1 파이프라인 복사본 |

"가"(Loop 없이 Job 1건)는 Loop 한 회차와 같은 구조라 이미 확인된 것으로 봅니다.

## 지금까지 확인된 것과 새로 확인할 것

| 구분 | 내용 |
|---|---|
| 확인됨 (그대로 재사용) | MetaTable Bash 의 List 출력, Loop in sequence, 테이블 정보 조회 Bash 의 String 출력 → Job 파라미터, Condition Response 링크 조건, Continue pipeline on error, fail_log INSERT, ETL 이전 SQL 의 base_dt DELETE, KST base_dt/ld_dtm, Job 경고 한도 제한 없음, LOB Array size 1, `APT_MAX_MSG_SIZE` |
| 다에서 새로 | Loop in parallel, **같은 Job 의 동시 실행**, fail_log 동시 INSERT, 런타임 동시 실행 한도 |
| 마에서 새로 | `meta_split.sh` (한 번도 실행 안 해 봄), Loop 여러 개를 나란히, 빈 목록 Loop, Wait for all results |
| 라에서 새로 | Simple condition (출력값 비교), 분기 노드, Job 2개 중 하나만 실행, Loop 항목에서 값 꺼내는 식 |

## 공통 준비 (처음 한 번)

**1. 메타 백업** - 시험할 때마다 `use_yn` 을 바꾸므로 되돌릴 기준을 남깁니다.

```sql
CREATE TABLE raw_struct.temp.temp_tbl_meta_bak_1224 AS
SELECT * FROM raw_struct.temp.temp_tbl_meta;
```

되돌릴 때 (시스템 단위):

```sql
UPDATE raw_struct.temp.temp_tbl_meta SET use_yn = 'N' WHERE lower(src_sys_cd) = 'eam';
UPDATE raw_struct.temp.temp_tbl_meta SET use_yn = 'Y'
WHERE lower(src_sys_cd) = 'eam'
  AND lower(src_tbl) IN (SELECT lower(src_tbl) FROM raw_struct.temp.temp_tbl_meta_bak_1224
                         WHERE lower(src_sys_cd) = 'eam' AND use_yn = 'Y');
```

**2. 스케줄 확인** - 기존 시스템별 파이프라인에 스케줄(Job 예약)이 걸려 있으면 시험하는 동안 끕니다. 기존 것과 시험용이 같은 날 겹쳐 돌면 같은 RAW 테이블에 동시에 써서 실패합니다.

**3. 결과 기록표** - 단계마다 아래 표를 채워 두면 단위테스트 결과서에 그대로 옮길 수 있습니다.

| 단계 | 대상 테이블 수 | 동시 실행 수 | 전체 시간 | 성공 / 실패 | 특이사항 |
|---|---|---|---|---|---|
| 기준 (순차) | | 1 | | | |
| 다 (병렬 2) | | 2 | | | |
| 마 | | | | | |
| 라 | | | | | |

## 공통 규칙 (모든 단계)

1. **같은 RAW 테이블에 동시에 쓰지 않습니다.** Iceberg 는 같은 테이블 동시 쓰기를 지원하지 않습니다. 이런 경우에 생깁니다.
   - 기존 파이프라인과 복사본을 같이 돌릴 때
   - 새 Loop 를 만들고 기존 Loop 를 MetaTable 에 연결한 채로 둘 때 (같은 목록을 두 Loop 가 동시에 돎)
   - 메타에 같은 테이블이 두 번 있을 때
2. **노드 하나에 들어오는 링크는 하나로 둡니다.** 갈라진 길을 한 노드로 모을 때는 Wait for any result / Wait for all results 노드를 씁니다. 실패 기록 노드도 실패할 수 있는 노드마다 따로 둡니다 (지금 ParamFail_logging, ETL_Fail_logging 를 나눈 것과 같음).
3. **노드나 파이프라인을 복사한 뒤에는 네 가지를 다시 봅니다.** Bash 노드 환경 변수 값(비면 `PRESTO_URL unbound` 같은 오류), Job 파라미터가 가리키는 노드, 링크 조건, 오류 정책.
4. **새 Job 을 만들면** Job 설정에서 경고 한도를 "제한 없음"으로 바꿉니다 (Flow 설정만 바꾸면 반영 안 됨). 연결 자산을 바꾸면 다시 컴파일합니다.
5. **2KB**: 테이블 정보 조회 로그에 `col_list가 2KB를 넘음` 경고가 나온 테이블이 있으면, 그 파라미터가 잘릴 수 있습니다. DB 원천 Flow 에도 `APT_MAX_MSG_SIZE` 환경 변수(Veeva 에서 큰 응답을 해결한 설정)를 추가해 두는 것을 검토합니다.
6. **Veeva(EQUIS) 파이프라인은 순차로 둡니다.** 객체가 달라도 모두 같은 `veeva_json` 에 쓰고(이전 SQL DELETE 포함), Vault 호출 한도(5분 단위)도 있습니다.
7. **공유 런타임 설정**(DataStage 동시 실행 한도 등)은 직접 바꾸지 않고 플랫폼 담당자에게 확인합니다.
8. 동시 실행 수는 원천 DB 가 견디는 접속 수 안에서 정합니다. 운영 DB 이므로 2부터 시작합니다.

## 스크립트

| 파일 | 쓰는 곳 |
|---|---|
| [fail_log_retry.sh](fail_log_retry.sh) | 병렬 Loop 의 실패 기록 노드. 동시 INSERT 충돌 시 최대 5번 재시도 |
| [meta_split.sh](meta_split.sh) | 마의 MetaTable. 메타를 한 번 읽어 `<시스템>_list` 로 나눠 출력 |
| [table_info_jobkey.sh](table_info_jobkey.sh) | 라의 테이블 정보 조회. 기존 스크립트에 `job_key` 출력을 더한 것 |
| [branch_job_key.sh](branch_job_key.sh) | 라의 분기 노드. `job_key` 를 다시 출력해 다음 링크에서 비교하게 함 |

Bash 스크립트는 모두 맨 위 인증서 칸(있는 경우)만 채우고 나머지는 그대로 붙여 넣습니다.
