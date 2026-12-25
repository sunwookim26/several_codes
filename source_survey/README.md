# 원천 테이블 조사 (LIMS · EAM)

테이블마다 **매일 전체를 받을지, 바뀐 것만 받을지**를 정하기 위한 조사입니다.
업무 데이터는 읽지 않고 DB 의 구조 정보만 읽으므로 원천 부하가 거의 없습니다.

| 순서 | 문서 | 하는 일 | 실행하는 곳 |
|---|---|---|---|
| 1 | 이 문서의 1번 | 결과를 저장할 테이블 2개 만들기 | DBeaver (Presto) |
| 2 | [1_LIMS_MSSQL.md](1_LIMS_MSSQL.md) | LIMS1, LIMS2 조사 쿼리 | DataStage 원천 커넥터 |
| 3 | [2_EAM_Db2.md](2_EAM_Db2.md) | EAM 조사 쿼리 | DataStage 원천 커넥터 |
| 4 | [3_조회_분류.md](3_조회_분류.md) | 건수 · 컬럼 · 타입 · PK 보기, 적재 방식 자동 분류 | DBeaver (Presto) |

원천마다 쿼리는 2개입니다.

| 쿼리 | 한 행 | 담는 것 |
|---|---|---|
| ① 테이블 | 테이블 1개 | 건수, 용량, 한 행 평균 크기, 테이블/뷰 구분 |
| ② 컬럼 | 컬럼 1개 | 순서, 이름, 타입, 길이, NULL 여부, PK 순번, 고유 인덱스 순번, 인덱스 여부 |

PK, 수정일시 후보, 긴 컬럼은 ② 를 저장해 두고 DBeaver 에서 계산합니다. 원천을 다시 조회하지 않습니다.

## 1. 저장 테이블 만들기 (DBeaver, 처음 한 번)

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_tbl_info (
    src_sys_cd    varchar,
    sch           varchar,
    tbl           varchar,
    obj_type      varchar,
    cnt           bigint,
    total_mb      bigint,
    lob_mb        bigint,
    avg_row_bytes bigint,
    stat_time     varchar
) WITH (format = 'PARQUET');

CREATE TABLE IF NOT EXISTS raw_struct.temp.src_col_info (
    src_sys_cd  varchar,
    sch         varchar,
    tbl         varchar,
    col_no      integer,
    col_name    varchar,
    data_type   varchar,
    max_len     integer,
    prec        integer,
    scl         integer,
    nullable_yn varchar,
    pk_no       integer,
    uk_no       integer,
    idx_yn      varchar
) WITH (format = 'PARQUET');
```

## 2. DataStage Flow (원천마다 2개)

```
원천 커넥터 → Presto
```

| 노드 | 항목 | 값 |
|---|---|---|
| Flow 파라미터 | `p_sys` (String) | `lims1`, `lims2`, `eam` 중 하나. 메타의 `src_sys_cd` 를 **소문자로** 쓴 값 |
| 원천 커넥터 | SELECT 문 | 각 문서의 ① 또는 ② |
| 원천 커넥터 | RCP | 켬 (Output 컬럼을 정의하지 않음) |
| 원천 커넥터 | Execution mode | **Sequential**. 병렬이면 조건이 자동으로 붙어 결과가 틀어짐 |
| 원천 커넥터 | 행 한계 (Row limit) | 비움 |
| Presto | Write mode / Table action | Ingest / Append |
| Presto | 테이블 | ① → `raw_struct.temp.src_tbl_info`, ② → `raw_struct.temp.src_col_info` |
| Presto | 이전 SQL | ① `DELETE FROM raw_struct.temp.src_tbl_info WHERE src_sys_cd = '#p_sys#'`<br>② `DELETE FROM raw_struct.temp.src_col_info WHERE src_sys_cd = '#p_sys#'` |

- 시스템 코드를 파라미터 하나로 쓰므로 SELECT 와 이전 SQL 이 서로 달라질 일이 없습니다. 단독 실행 때 `p_sys` 가 비어 있지 않은지만 확인합니다.
- LIMS2 는 LIMS1 Flow 를 복사해 **연결 자산과 `p_sys`** 만 바꿉니다.
- 새 Job 은 경고 한도를 "제한 없음"으로 둡니다.
- 다시 돌리면 그 시스템의 이전 결과를 지우고 새로 넣습니다.
- Peek 으로 먼저 보고 싶으면 SELECT 의 `#p_sys#` 를 그대로 두고 Presto 자리에 Peek 을 연결합니다 (앞의 몇 줄만 찍힘).

## 3. 할 일

- [ ] 저장 테이블 2개 만들기
- [ ] LIMS1 ①, ② 실행
- [ ] LIMS2 ①, ② 실행
- [ ] EAM ①, ② 실행
- [ ] [3_조회_분류.md](3_조회_분류.md) 1번으로 빠진 테이블 확인
- [ ] 분류 결과 만들기 → 원천 담당자에게 물어볼 목록 정리
