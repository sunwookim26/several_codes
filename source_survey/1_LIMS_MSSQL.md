# LIMS1 · LIMS2 조사 쿼리 (MS SQL)

Flow 설정은 [README.md](README.md) 의 2번을 봅니다. DB 의 전체 테이블을 가져옵니다 (② 는 뷰 포함). 적재 대상만 고르는 것은 저장한 뒤 DBeaver 에서 합니다.

## ① 테이블별 건수 → `src_row_count`

```sql
SELECT '#p_sys#' AS src_sys_cd, s.name AS sch, t.name AS tbl, SUM(p.rows) AS cnt
FROM sys.tables t
JOIN sys.schemas s ON s.schema_id = t.schema_id
JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
GROUP BY s.name, t.name
```

- `cnt` 는 DB 가 관리하는 건수라 실제와 조금 다를 수 있습니다.
- 조회 권한이 있는 테이블만 나옵니다. 뷰는 건수가 없어 나오지 않습니다.
- DB 의 전체 테이블이 나오므로 적재 대상보다 훨씬 많은 것이 정상입니다.

### 테이블 하나만 정확한 건수가 필요할 때

테이블을 끝까지 읽으므로 업무가 적은 시간에 하나씩 실행합니다.

```sql
SELECT COUNT_BIG(*) AS cnt FROM dbo.테이블명
```

## ② 컬럼 목록 · 타입 · PK → `src_col_info`

```sql
SELECT '#p_sys#' AS src_sys_cd,
       s.name AS sch,
       o.name AS tbl,
       CAST(c.column_id AS int) AS col_no,
       c.name AS col_name,
       CAST(LOWER(COALESCE(TYPE_NAME(c.system_type_id), TYPE_NAME(c.user_type_id))) AS varchar(128)) AS data_type,
       CAST(CASE WHEN c.max_length = -1 THEN -1
                 WHEN TYPE_NAME(c.system_type_id) IN ('nchar', 'nvarchar') THEN c.max_length / 2
                 ELSE c.max_length END AS int) AS max_len,
       CAST(c.precision AS int) AS prec,
       CAST(c.scale AS int) AS scl,
       CASE WHEN c.is_nullable = 1 THEN 'Y' ELSE 'N' END AS nullable_yn,
       CAST(COALESCE(pk.key_ordinal, 0) AS int) AS pk_no,
       CAST(COALESCE(uk.key_ordinal, 0) AS int) AS uk_no,
       CASE WHEN ix.column_id IS NOT NULL THEN 'Y' ELSE 'N' END AS idx_yn
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
JOIN sys.columns c ON c.object_id = o.object_id
LEFT JOIN (
    SELECT ic.object_id, ic.column_id, ic.key_ordinal
    FROM sys.indexes i
    JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
    WHERE i.is_primary_key = 1 AND ic.key_ordinal > 0
) pk ON pk.object_id = c.object_id AND pk.column_id = c.column_id
LEFT JOIN (
    SELECT ic.object_id, ic.column_id, ic.key_ordinal
    FROM (
        SELECT i.object_id, i.index_id,
               ROW_NUMBER() OVER (PARTITION BY i.object_id ORDER BY COUNT(*), i.index_id) AS rn
        FROM sys.indexes i
        JOIN sys.index_columns k ON k.object_id = i.object_id AND k.index_id = i.index_id AND k.key_ordinal > 0
        WHERE i.is_unique = 1 AND i.is_primary_key = 0 AND i.has_filter = 0
        GROUP BY i.object_id, i.index_id
    ) u
    JOIN sys.index_columns ic ON ic.object_id = u.object_id AND ic.index_id = u.index_id
    WHERE u.rn = 1 AND ic.key_ordinal > 0
) uk ON uk.object_id = c.object_id AND uk.column_id = c.column_id
LEFT JOIN (
    SELECT DISTINCT ic.object_id, ic.column_id
    FROM sys.index_columns ic
    WHERE ic.key_ordinal = 1
) ix ON ix.object_id = c.object_id AND ix.column_id = c.column_id
WHERE o.type IN ('U', 'V')
  AND o.is_ms_shipped = 0
```

| 컬럼 | 뜻 |
|---|---|
| `data_type` | 기본 타입 이름. 사용자 정의 타입은 원래 타입으로 풀어서 나옴 |
| `max_len` | 문자열은 글자 수(`char`, `varchar` 는 바이트). `-1` 은 `max` 타입 |
| `prec`, `scl` | 숫자의 전체 자릿수, 소수 자릿수 |
| `pk_no` | PK 안에서 몇 번째 컬럼인지. `0` 이면 PK 아님 |
| `uk_no` | PK 가 아닌 고유 인덱스 중 컬럼 수가 가장 적은 것의 순번. PK 가 없을 때 대신 씀 |
| `idx_yn` | 어떤 인덱스의 **첫 번째** 컬럼이면 `Y`. 증분 조건으로 쓸 때 빨리 찾을 수 있음 |

**주의**: MS SQL 의 `timestamp`(`rowversion`) 타입은 시각이 아니라 행이 바뀔 때마다 커지는 번호입니다. 날짜로는 쓸 수 없지만 증분 기준으로는 좋습니다.

## 테이블 하나만 바로 보고 싶을 때

② 의 맨 아래에 한 줄을 추가하고 Peek 으로 봅니다.

```sql
  AND s.name = 'dbo' AND o.name = '테이블명'
```
