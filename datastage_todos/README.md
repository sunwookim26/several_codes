# DataStage 파이프라인 확장 할 일

지금 확인된 구조(메타 조회 → Loop in sequence → 테이블마다 Job)에서 하나씩 더해 가는 순서입니다.

| 순서 | 문서 | 하는 일 | 대상 |
|---|---|---|---|
| 1 | [1_다_병렬Loop.md](1_다_병렬Loop.md) | Loop in sequence → Loop in parallel, 동시에 2건 | EAM 또는 LIMS 파이프라인 |
| 2 | [2_마_원천별동시실행.md](2_마_원천별동시실행.md) | 파이프라인 1개에 시스템별 Loop를 나란히 두고 동시에 | EAM + LIMS1 + LIMS2 |
| 3 | [3_라_분기.md](3_라_분기.md) | 한 목록 안에서 테이블마다 다른 Job 실행 (예: LOB 테이블만 Array size 1 Job) | 필요해질 때 |

스크립트:

| 파일 | 쓰는 곳 |
|---|---|
| [fail_log_retry.sh](fail_log_retry.sh) | 병렬 Loop의 실패 기록 노드. 동시 INSERT 충돌 시 재시도 |
| [meta_split.sh](meta_split.sh) | 원천별 동시 실행의 MetaTable. 메타를 한 번 읽어 `<시스템>_list` 로 나눠 출력 |

## 공통 규칙

- **대상 테이블이 다르면 같이 돌리고, 같으면 줄을 세웁니다.** Iceberg 는 같은 테이블에 동시에 쓰는 것을 지원하지 않습니다.
- **Veeva 파이프라인은 순차로 둡니다.** 객체가 달라도 모두 같은 `veeva_json` 에 쓰고(이전 SQL DELETE 포함), Vault 호출 한도(5분 단위)도 있습니다.
- 동시 실행 수는 원천 DB 가 견디는 접속 수 안에서 정합니다. 운영 DB 이므로 처음에는 2로 시작합니다.
- 바꾸기 전에 기존 파이프라인을 **복사해서** 시험하고, 확인되면 바꿉니다.
