# temp 테이블 DDL

`raw_struct.temp` 에 만든 테이블 6개의 CREATE 문입니다. DBeaver(Presto)에서 실행합니다. 이미 있는 테이블은 그대로 두고 없는 것만 만듭니다.

| 테이블 | 용도 |
|---|---|
| [temp_tbl_meta](#temp_tbl_meta) | 적재 대상 테이블 목록 |
| [src_row_count](#src_row_count) | 원천 테이블별 건수 |
| [src_index_info](#src_index_info) | 원천 테이블별 PK · 인덱스 |
| [veeva_raw](#veeva_raw) | Veeva Object 목록 조회 응답 |
| [veeva_meta_json](#veeva_meta_json) | Veeva Object 별 필드 조회 응답 |
| [veeva_json](#veeva_json) | Veeva Object 별 VQL 조회 응답 |

## temp_tbl_meta

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.temp_tbl_meta (
    src_sys_cd varchar,     -- 시스템 코드. 소문자로 바꾸면 RAW 스키마
    src_schema varchar,     -- 원천 스키마
    src_tbl    varchar,     -- 원천 테이블. 소문자로 바꾸면 RAW 테이블
    where_cond varchar,     -- 조회 조건. 전체면 비움 또는 1=1
    use_yn     varchar,     -- 적재 대상이면 Y
    vql        varchar      -- Veeva 만 사용. Object 를 조회할 VQL
) WITH (format = 'PARQUET');
```

## src_row_count

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_row_count (
    src_sys_cd varchar,     -- 시스템 코드 (소문자)
    sch        varchar,     -- 원천 스키마
    tbl        varchar,     -- 원천 테이블
    cnt        bigint       -- 건수 (DB 가 관리하는 값)
) WITH (format = 'PARQUET');
```

## src_index_info

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_index_info (
    src_sys_cd varchar,     -- 시스템 코드 (소문자)
    sch        varchar,     -- 원천 스키마
    tbl        varchar,     -- 원천 테이블
    tbl_type   varchar,     -- TABLE / VIEW
    cnt        bigint,      -- 건수 (DB 가 관리하는 값)
    idx_name   varchar,     -- 인덱스 이름
    idx_kind   varchar,     -- PK / UNIQUE / INDEX / NONE
    idx_type   varchar,     -- CLUSTERED / NONCLUSTERED
    key_cols   varchar,     -- 인덱스 컬럼 (순서대로)
    key_types  varchar,     -- key_cols 와 같은 순서의 타입
    null_yn    varchar,     -- 키 컬럼에 NULL 이 들어갈 수 있으면 Y
    filter_yn  varchar      -- 일부 행만 담은 인덱스면 Y
) WITH (format = 'PARQUET');
```

## veeva_raw

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.veeva_raw (
    api_name varchar,       -- 어떤 호출인지 (예: objects)
    resp     varchar        -- 응답 전체 (JSON)
) WITH (format = 'PARQUET');
```

## veeva_meta_json

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.veeva_meta_json (
    base_dt     date,       -- 기준일
    object_name varchar,    -- Object 이름
    resp        varchar     -- 응답 전체 (JSON)
) WITH (format = 'PARQUET');
```

## veeva_json

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.veeva_json (
    base_dt     varchar,    -- 기준일 (yyyy-mm-dd 문자열)
    object_name varchar,    -- Object 이름
    resp        varchar,    -- 응답 전체 (JSON). 페이지마다 한 행
    page_no     integer     -- 페이지 번호
) WITH (format = 'PARQUET');
```

## 실제 테이블과 비교하기

위 CREATE 문과 컬럼, 순서가 같은지 봅니다.

```sql
SELECT table_name, ordinal_position, column_name, data_type
FROM raw_struct.information_schema.columns
WHERE table_schema = 'temp'
  AND table_name IN ('temp_tbl_meta', 'src_row_count', 'src_index_info', 'veeva_raw', 'veeva_meta_json', 'veeva_json')
ORDER BY table_name, ordinal_position;
```
