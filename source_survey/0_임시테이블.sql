-- 원천 조사용 임시 테이블 (DBeaver, Presto 에서 처음 한 번 실행)
-- IF NOT EXISTS 라서 이미 있는 테이블은 그대로 두고 없는 것만 만든다.

-- 1) 테이블별 건수 (LIMS1, LIMS2, EAM 공용)
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_row_count (
    src_sys_cd varchar,
    sch        varchar,
    tbl        varchar,
    cnt        bigint
) WITH (format = 'PARQUET');

-- 2) 컬럼 목록 · 타입 · PK (LIMS1, LIMS2, EAM 공용)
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

-- 3) Maximo 가 관리하는 PK (EAM 만, 선택)
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_maximo_pk (
    object_name varchar,
    col_name    varchar,
    pk_seq      integer
) WITH (format = 'PARQUET');

-- 4) 적재 방식 분류 결과 (적재 대상 테이블 1개 = 1행)
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_survey_result (
    src_sys_cd varchar,
    sch        varchar,
    tbl        varchar,
    cnt        bigint,
    col_cnt    bigint,
    pk_cols    varchar,
    uk_cols    varchar,
    chg_cols   varchar,
    crt_cols   varchar,
    long_cols  varchar,
    load_type  varchar,
    long_yn    varchar
) WITH (format = 'PARQUET');

-- 확인: 4행이 나와야 함
SELECT table_name
FROM raw_struct.information_schema.tables
WHERE table_schema = 'temp'
  AND table_name IN ('src_row_count', 'src_col_info', 'src_maximo_pk', 'src_survey_result')
ORDER BY table_name;
