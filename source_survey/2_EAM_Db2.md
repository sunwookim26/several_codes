# EAM 조사 쿼리 (Db2 11.1)

Flow 설정은 [README.md](README.md) 의 2번을 봅니다. `원천스키마` 는 메타의 `src_schema` 값으로 **대문자** 그대로 바꿉니다 (① 1곳, ② 1곳).

## ① 테이블별 건수 · 용량 → `src_tbl_info`

```sql
SELECT '#p_sys#' AS src_sys_cd,
       RTRIM(T.TABSCHEMA) AS sch,
       T.TABNAME AS tbl,
       CASE WHEN T.TYPE = 'V' THEN 'V' ELSE 'T' END AS obj_type,
       CASE WHEN T.TYPE <> 'V' AND T.CARD >= 0 THEN T.CARD END AS cnt,
       CASE WHEN T.CARD >= 0 AND T.AVGROWSIZE >= 0
            THEN T.CARD * BIGINT(T.AVGROWSIZE) / 1048576 END AS total_mb,
       CAST(NULL AS BIGINT) AS lob_mb,
       CASE WHEN T.AVGROWSIZE >= 0 THEN BIGINT(T.AVGROWSIZE) END AS avg_row_bytes,
       VARCHAR_FORMAT(T.STATS_TIME, 'YYYY-MM-DD HH24:MI:SS') AS stat_time
FROM SYSCAT.TABLES T
WHERE T.TABSCHEMA = '원천스키마'
  AND T.TYPE IN ('T', 'V', 'S')
WITH UR
```

| 컬럼 | 뜻 |
|---|---|
| `cnt` | **마지막 통계 수집 때의 건수.** 통계가 없으면 비어 있음 |
| `stat_time` | 통계를 수집한 시각. 오래됐으면 건수가 실제와 많이 다를 수 있음 |
| `total_mb` | 건수 × 한 행 평균 크기로 계산한 대략의 값. 긴 컬럼(LOB)은 빠져 있을 수 있음 |
| `lob_mb` | Db2 는 이 방법으로 알 수 없어 비워 둠. 긴 컬럼 여부는 ② 로 확인 |

## ② 컬럼 목록 · 타입 · PK → `src_col_info`

```sql
SELECT '#p_sys#' AS src_sys_cd,
       RTRIM(C.TABSCHEMA) AS sch,
       C.TABNAME AS tbl,
       INTEGER(C.COLNO) + 1 AS col_no,
       C.COLNAME AS col_name,
       LOWER(C.TYPENAME) AS data_type,
       INTEGER(C.LENGTH) AS max_len,
       CASE WHEN C.TYPENAME = 'DECIMAL' THEN INTEGER(C.LENGTH) ELSE 0 END AS prec,
       INTEGER(C.SCALE) AS scl,
       C.NULLS AS nullable_yn,
       COALESCE(INTEGER(C.KEYSEQ), 0) AS pk_no,
       COALESCE(INTEGER(UK.COLSEQ), 0) AS uk_no,
       CASE WHEN IX.COLNAME IS NOT NULL THEN 'Y' ELSE 'N' END AS idx_yn
FROM SYSCAT.COLUMNS C
JOIN SYSCAT.TABLES T
  ON T.TABSCHEMA = C.TABSCHEMA AND T.TABNAME = C.TABNAME
LEFT JOIN (
    SELECT U.TABSCHEMA, U.TABNAME, K.COLNAME, K.COLSEQ
    FROM (
        SELECT I.TABSCHEMA, I.TABNAME, I.INDSCHEMA, I.INDNAME,
               ROW_NUMBER() OVER (PARTITION BY I.TABSCHEMA, I.TABNAME ORDER BY I.COLCOUNT, I.INDNAME) AS RN
        FROM SYSCAT.INDEXES I
        WHERE I.UNIQUERULE = 'U'
    ) U
    JOIN SYSCAT.INDEXCOLUSE K ON K.INDSCHEMA = U.INDSCHEMA AND K.INDNAME = U.INDNAME
    WHERE U.RN = 1 AND K.COLORDER <> 'I'
) UK ON UK.TABSCHEMA = C.TABSCHEMA AND UK.TABNAME = C.TABNAME AND UK.COLNAME = C.COLNAME
LEFT JOIN (
    SELECT DISTINCT I.TABSCHEMA, I.TABNAME, K.COLNAME
    FROM SYSCAT.INDEXES I
    JOIN SYSCAT.INDEXCOLUSE K ON K.INDSCHEMA = I.INDSCHEMA AND K.INDNAME = I.INDNAME
    WHERE K.COLSEQ = 1
) IX ON IX.TABSCHEMA = C.TABSCHEMA AND IX.TABNAME = C.TABNAME AND IX.COLNAME = C.COLNAME
WHERE C.TABSCHEMA = '원천스키마'
  AND T.TYPE IN ('T', 'V', 'S')
WITH UR
```

컬럼 뜻은 [1_LIMS_MSSQL.md](1_LIMS_MSSQL.md) 의 ② 와 같습니다. 다른 점만 적습니다.

- `max_len` 은 바이트입니다. `clob`, `blob` 은 정의된 최대 크기가 나옵니다.
- `prec` 는 `decimal` 일 때만 채웁니다.

## Maximo 에서 알아둘 점

- **DB 에 PK 가 선언되어 있지 않은 테이블이 많을 수 있습니다.** Maximo 는 PK 를 자기 메타 테이블에서 관리합니다. `pk_no` 가 모두 0이면 고유 인덱스(`uk_no`)를 보고, 아래 쿼리로 Maximo 가 정한 PK 도 확인합니다.

  ```sql
  SELECT OBJECTNAME, ATTRIBUTENAME, PRIMARYKEYCOLSEQ
  FROM 원천스키마.MAXATTRIBUTE
  WHERE PRIMARYKEYCOLSEQ IS NOT NULL
  ORDER BY OBJECTNAME, PRIMARYKEYCOLSEQ
  WITH UR
  ```

  이 쿼리만 구조 정보가 아니라 Maximo 테이블을 읽습니다 (크지 않은 설정 테이블). 조회 권한이 없으면 건너뜁니다.

- **`ROWSTAMP` 컬럼**은 시각이 아니라 행이 저장될 때 바뀌는 번호로 쓰입니다. 증분 기준 후보이지만, Maximo 화면이 아닌 곳(DB 에서 직접 수정, 일괄 작업)에서도 바뀌는지 담당자에게 확인해야 합니다.
- `CHANGEDATE` 는 테이블마다 뜻이 다를 수 있습니다. 모든 수정에 바뀌는지, 상태가 바뀔 때만 바뀌는지 확인합니다.

## 테이블 하나만 바로 보고 싶을 때

`WITH UR` 앞에 한 줄을 추가하고 Peek 으로 봅니다. ② 는 `T` 대신 `C` 로 써도 같습니다.

```sql
  AND T.TABNAME = '테이블명'
```
