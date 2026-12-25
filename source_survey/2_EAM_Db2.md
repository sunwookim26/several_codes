# EAM 조사 쿼리 (Db2 11.1)

Flow 설정은 [README.md](README.md) 의 2번을 봅니다. `원천스키마` 는 메타의 `src_schema` 값으로 **대문자** 그대로 바꿉니다 (쿼리마다 1곳).

## ① 테이블별 건수 → `src_row_count`

```sql
SELECT '#p_sys#' AS src_sys_cd, RTRIM(T.TABSCHEMA) AS sch, T.TABNAME AS tbl, T.CARD AS cnt
FROM SYSCAT.TABLES T
WHERE T.TABSCHEMA = '원천스키마' AND T.TYPE = 'T'
WITH UR
```

`cnt` 는 **마지막 통계 수집 때의 건수**이고, `-1` 이면 통계가 없는 것입니다. 통계가 오래된 테이블이 얼마나 있는지 Peek 으로 한 번 봅니다.

```sql
SELECT DATE(T.STATS_TIME) AS stat_dt, COUNT(*) AS tbl_cnt
FROM SYSCAT.TABLES T
WHERE T.TABSCHEMA = '원천스키마' AND T.TYPE = 'T'
GROUP BY DATE(T.STATS_TIME)
ORDER BY 1
WITH UR
```

대부분이 몇 달 전이면 건수를 그대로 믿지 말고, 100만 건 근처인 테이블은 담당자에게 확인합니다.

### 테이블 하나만 정확한 건수가 필요할 때

테이블을 끝까지 읽으므로 업무가 적은 시간에 하나씩 실행합니다.

```sql
SELECT COUNT_BIG(*) AS cnt FROM 원천스키마.테이블명 WITH UR
```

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

## ③ Maximo 가 관리하는 PK → `src_maximo_pk` (선택)

```sql
SELECT OBJECTNAME AS object_name, ATTRIBUTENAME AS col_name, INTEGER(PRIMARYKEYCOLSEQ) AS pk_seq
FROM 원천스키마.MAXATTRIBUTE
WHERE PRIMARYKEYCOLSEQ IS NOT NULL
WITH UR
```

- Flow 는 ② 와 같고, Presto 테이블은 `raw_struct.temp.src_maximo_pk`, 이전 SQL 은 `DELETE FROM raw_struct.temp.src_maximo_pk` 입니다.
- 이 쿼리만 구조 정보가 아니라 Maximo 설정 테이블을 읽습니다 (크지 않음). 조회 권한이 없으면 건너뜁니다.

## Maximo 에서 알아둘 점

- **DB 에 PK 가 선언되어 있지 않은 테이블이 많을 수 있습니다.** Maximo 는 PK 를 자기 메타 테이블에서 관리합니다. `pk_no` 가 모두 0이면 고유 인덱스(`uk_no`)를 보고, 위의 ③ 으로 Maximo 가 정한 PK 도 가져옵니다.
- **`ROWSTAMP` 컬럼**은 시각이 아니라 행이 저장될 때 바뀌는 번호로 쓰입니다. 증분 기준 후보이지만, Maximo 화면이 아닌 곳(DB 에서 직접 수정, 일괄 작업)에서도 바뀌는지 담당자에게 확인해야 합니다.
- `CHANGEDATE` 는 테이블마다 뜻이 다를 수 있습니다. 모든 수정에 바뀌는지, 상태가 바뀔 때만 바뀌는지 확인합니다.

## 테이블 하나만 바로 보고 싶을 때

`WITH UR` 앞에 한 줄을 추가하고 Peek 으로 봅니다. ② 는 `T` 대신 `C` 로 써도 같습니다.

```sql
  AND T.TABNAME = '테이블명'
```
