# PK · 인덱스 조회 (복사용)

원천의 PK 와 인덱스를 조회해 `raw_struct.temp.src_index_info` 에 저장합니다. 결과 보는 법은 [1_원천조사.md](../TODOS/1_원천조사.md) 에 있습니다.

**바꿀 것 2가지**

- `시스템코드` : 메타 테이블에 쓴 시스템 코드 (**소문자**)
- `(대상목록)` : 2번 결과의 `tbl_list` 를 괄호까지 통째로

## 1. 저장할 테이블 만들기 (DBeaver, 처음 한 번)

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.src_index_info (
    src_sys_cd varchar,
    sch        varchar,
    tbl        varchar,
    tbl_type   varchar,
    cnt        bigint,
    idx_name   varchar,
    idx_kind   varchar,
    idx_type   varchar,
    key_cols   varchar,
    key_types  varchar,
    null_yn    varchar,
    filter_yn  varchar
) WITH (format = 'PARQUET');
```

## 2. 대상목록 뽑기 (DBeaver, 시스템마다)

```sql
SELECT count(DISTINCT lower(src_schema) || '.' || lower(src_tbl)) AS tbl_cnt,
       '(' || array_join(array_agg(DISTINCT '''' || lower(src_schema) || '.' || lower(src_tbl) || ''''), ', ') || ')' AS tbl_list
FROM raw_struct.temp.temp_tbl_meta
WHERE lower(src_sys_cd) = '시스템코드';
```

## 3. DataStage Flow 만들기 (시스템마다 하나)

```
원천 커넥터 → Presto
```

### 3-1. 원천 커넥터

| 설정 | 값 |
|---|---|
| SELECT 문 | 아래에서 원천에 맞는 것 (끝에 `;` 없음) |
| Generate SQL at runtime | 끔 |
| Runtime column propagation | 켬 |
| Execution mode | **Sequential** |
| Partitioned reads | 끔 (항목이 있을 때) |
| 행 한계 (Row limit) | 비움 |

**MS SQL Server**

```sql
SELECT '시스템코드' AS src_sys_cd,
       s.name AS sch,
       o.name AS tbl,
       CASE WHEN o.type = 'V' THEN 'VIEW' ELSE 'TABLE' END AS tbl_type,
       (SELECT SUM(p.rows) FROM sys.partitions p
        WHERE p.object_id = o.object_id AND p.index_id IN (0, 1)) AS cnt,
       i.name AS idx_name,
       CASE WHEN i.index_id IS NULL THEN 'NONE'
            WHEN i.is_primary_key = 1 THEN 'PK'
            WHEN i.is_unique = 1 THEN 'UNIQUE'
            ELSE 'INDEX' END AS idx_kind,
       i.type_desc AS idx_type,
       CAST(STUFF((SELECT ', ' + c.name
                   FROM sys.index_columns ic
                   JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                   WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.key_ordinal > 0
                   ORDER BY ic.key_ordinal
                   FOR XML PATH('')), 1, 2, '') AS nvarchar(4000)) AS key_cols,
       CAST(STUFF((SELECT ', ' + LOWER(COALESCE(TYPE_NAME(c.system_type_id), TYPE_NAME(c.user_type_id)))
                   FROM sys.index_columns ic
                   JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                   WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.key_ordinal > 0
                   ORDER BY ic.key_ordinal
                   FOR XML PATH('')), 1, 2, '') AS nvarchar(4000)) AS key_types,
       CASE WHEN EXISTS (SELECT 1
                         FROM sys.index_columns ic
                         JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                         WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id
                           AND ic.key_ordinal > 0 AND c.is_nullable = 1)
            THEN 'Y' ELSE 'N' END AS null_yn,
       CASE WHEN i.has_filter = 1 THEN 'Y' ELSE 'N' END AS filter_yn
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
LEFT JOIN sys.indexes i
  ON i.object_id = o.object_id AND i.type IN (1, 2) AND i.is_disabled = 0 AND i.is_hypothetical = 0
WHERE o.type IN ('U', 'V')
  AND LOWER(s.name + '.' + o.name) IN (대상목록)
```

**DB2**

```sql
SELECT '시스템코드' AS src_sys_cd,
       RTRIM(T.TABSCHEMA) AS sch,
       T.TABNAME AS tbl,
       CASE T.TYPE WHEN 'V' THEN 'VIEW' ELSE 'TABLE' END AS tbl_type,
       T.CARD AS cnt,
       I.INDNAME AS idx_name,
       CASE WHEN I.INDNAME IS NULL THEN 'NONE'
            WHEN I.UNIQUERULE = 'P' THEN 'PK'
            WHEN I.UNIQUERULE = 'U' THEN 'UNIQUE'
            ELSE 'INDEX' END AS idx_kind,
       CASE WHEN I.INDEXTYPE = 'CLUS' THEN 'CLUSTERED'
            WHEN I.INDEXTYPE = 'REG' THEN 'NONCLUSTERED' END AS idx_type,
       K.KEY_COLS AS key_cols,
       K.KEY_TYPES AS key_types,
       COALESCE(K.NULL_YN, 'N') AS null_yn,
       'N' AS filter_yn
FROM SYSCAT.TABLES T
LEFT JOIN SYSCAT.INDEXES I
  ON I.TABSCHEMA = T.TABSCHEMA AND I.TABNAME = T.TABNAME AND I.INDEXTYPE IN ('CLUS', 'REG')
LEFT JOIN (
    SELECT U.INDSCHEMA, U.INDNAME,
           LISTAGG(U.COLNAME, ', ') WITHIN GROUP (ORDER BY U.COLSEQ) AS KEY_COLS,
           LISTAGG(LOWER(C.TYPENAME), ', ') WITHIN GROUP (ORDER BY U.COLSEQ) AS KEY_TYPES,
           MAX(C.NULLS) AS NULL_YN
    FROM SYSCAT.INDEXCOLUSE U
    JOIN SYSCAT.INDEXES X ON X.INDSCHEMA = U.INDSCHEMA AND X.INDNAME = U.INDNAME
    LEFT JOIN SYSCAT.COLUMNS C
      ON C.TABSCHEMA = X.TABSCHEMA AND C.TABNAME = X.TABNAME AND C.COLNAME = U.COLNAME
    WHERE U.COLORDER <> 'I'
    GROUP BY U.INDSCHEMA, U.INDNAME
) K ON K.INDSCHEMA = I.INDSCHEMA AND K.INDNAME = I.INDNAME
WHERE T.TYPE IN ('T', 'V', 'S')
  AND LOWER(RTRIM(T.TABSCHEMA) || '.' || T.TABNAME) IN (대상목록)
WITH UR
```

### 3-2. Presto

| 설정 | 값 |
|---|---|
| 연결 | 적재 Flow 와 같은 엔진 |
| 카탈로그 / 스키마 / 테이블 | `raw_struct` / `temp` / `src_index_info` |
| Write mode / Table action | Ingest / Append |
| 이전 SQL | 아래 |

```sql
DELETE FROM raw_struct.temp.src_index_info WHERE src_sys_cd = '시스템코드'
```

저장하고 컴파일한 뒤 실행합니다. 다시 실행하면 그 시스템의 이전 결과를 지우고 새로 넣습니다.

## 4. 확인하기 (DBeaver)

**유형별 개수**

```sql
SELECT key_status, count(*) AS tbl_cnt, sum(cnt) AS total_cnt
FROM (
  SELECT max(cnt) AS cnt,
         CASE WHEN max(tbl_type) = 'VIEW' THEN '5 뷰'
              WHEN count_if(idx_kind = 'PK') > 0 THEN '1 PK 있음'
              WHEN count_if(idx_kind = 'UNIQUE' AND filter_yn = 'N') > 0 THEN '2 고유 인덱스만'
              WHEN count_if(idx_kind <> 'NONE') > 0 THEN '3 일반 인덱스만'
              ELSE '4 아무것도 없음' END AS key_status
  FROM raw_struct.temp.src_index_info
  WHERE src_sys_cd = '시스템코드'
  GROUP BY sch, tbl
) t
GROUP BY key_status
ORDER BY key_status;
```

**빠진 테이블** (0행이면 정상. 나오면 이름이 다르거나 조회 권한이 없음)

```sql
SELECT DISTINCT m.src_schema, m.src_tbl
FROM raw_struct.temp.temp_tbl_meta m
LEFT JOIN raw_struct.temp.src_index_info x
  ON x.src_sys_cd = '시스템코드'
 AND lower(x.sch) = lower(m.src_schema)
 AND lower(x.tbl) = lower(m.src_tbl)
WHERE lower(m.src_sys_cd) = '시스템코드' AND x.tbl IS NULL;
```

**테이블마다 한 줄로 보기**

```sql
SELECT sch, tbl, max(cnt) AS cnt,
       CASE WHEN max(tbl_type) = 'VIEW' THEN '5 뷰'
            WHEN count_if(idx_kind = 'PK') > 0 THEN '1 PK 있음'
            WHEN count_if(idx_kind = 'UNIQUE' AND filter_yn = 'N') > 0 THEN '2 고유 인덱스만'
            WHEN count_if(idx_kind <> 'NONE') > 0 THEN '3 일반 인덱스만'
            ELSE '4 아무것도 없음' END AS key_status,
       max(CASE WHEN idx_kind = 'PK' THEN key_cols END) AS pk_cols,
       max(CASE WHEN idx_kind = 'PK' THEN key_types END) AS pk_types,
       array_join(array_agg(key_cols ORDER BY idx_name)
                  FILTER (WHERE idx_kind = 'UNIQUE' AND filter_yn = 'N'), ' | ') AS uk_cols,
       array_join(array_agg(key_cols ORDER BY idx_name)
                  FILTER (WHERE idx_kind = 'INDEX' OR filter_yn = 'Y'), ' | ') AS idx_cols
FROM raw_struct.temp.src_index_info
WHERE src_sys_cd = '시스템코드'
GROUP BY sch, tbl
ORDER BY key_status, cnt DESC;
```
