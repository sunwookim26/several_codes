# 3. VQL 호출 → RAW 적재 파이프라인

객체마다 메타 테이블에 저장한 VQL을 호출해 응답 JSON을 임시 테이블에 쌓고, Presto SQL로 펼쳐 RAW 테이블에 넣습니다.

순서:

0. 메타 테이블에 `vql` 컬럼 추가, VQL 채우기 (DBeaver)
1. 응답 JSON 임시 테이블 만들기 (DBeaver)
2. ETL 만들기: REST_KeepAlive → REST_Query → Presto
3. 파이프라인 만들기: Veeva_Auth → MetaTable → Loop { VQL_Info → Run DataStage job → Expand }
4. 저장 확인 (DBeaver)
5. RAW 테이블로 펼치기 (DBeaver로 먼저 확인, 파이프라인에서는 Expand 노드)

카탈로그·스키마 이름(`raw_struct.temp`, `raw_struct.시스템코드`)은 환경에 맞게 바꿉니다. `시스템코드` 는 메타 테이블에 넣은 시스템 코드(소문자)로 바꿉니다. RAW DDL은 [02_객체메타_DDL생성.md](02_객체메타_DDL생성.md)로 먼저 만들어 둡니다.

## 0. 메타 테이블에 VQL 넣기

### 0-1. 컬럼 추가

```sql
ALTER TABLE raw_struct.temp.temp_tbl_meta ADD COLUMN vql varchar;
```

### 0-2. UPDATE 문 만들기

RAW DDL 컬럼 순서(관리 컬럼 4개 제외)대로 VQL을 만들고, 객체마다 UPDATE 문을 뽑습니다. 관통테스트는 100건만 받도록 `PAGESIZE 100`을 붙였습니다.

```sql
WITH c AS (
    SELECT table_name,
           'SELECT ' || array_join(array_agg(column_name ORDER BY ordinal_position), ', ')
           || ' FROM ' || table_name || ' PAGESIZE 100' AS vql
    FROM raw_struct.information_schema.columns
    WHERE table_schema = '시스템코드'
      AND column_name NOT IN ('btch_id', 'base_dt', 'ld_dtm', 'src_sys_cd')
    GROUP BY table_name
)
SELECT c.table_name,
       length(c.vql) AS vql_len,
       'UPDATE raw_struct.temp.temp_tbl_meta SET vql = ''' || c.vql || ''''
       || ' WHERE lower(src_sys_cd) = ''시스템코드'' AND lower(src_tbl) = ''' || c.table_name || ''';' AS stmt
FROM c
JOIN raw_struct.temp.temp_tbl_meta m
  ON lower(m.src_tbl) = c.table_name AND lower(m.src_sys_cd) = '시스템코드'
ORDER BY vql_len DESC;
```

- `vql_len`이 1900을 넘는 객체는 파이프라인 파라미터 한도(2KB)에 걸립니다. 그 객체는 우선 `use_yn = 'N'`으로 빼 둡니다.
- 결과의 `stmt` 칸을 전부 복사해 DBeaver 편집기에 붙이고 스크립트 실행(Alt+X)합니다.
- 메타에 있는데 RAW 테이블이 없는 객체는 결과에 나오지 않습니다 (DDL부터 만듦).

`UPDATE`가 지원되지 않는다는 오류가 나면 해당 메타 행을 `DELETE`한 뒤 `vql`까지 채워 `INSERT`합니다.

### 0-3. 확인

```sql
SELECT src_tbl, use_yn, length(vql) AS vql_len, vql
FROM raw_struct.temp.temp_tbl_meta
WHERE lower(src_sys_cd) = '시스템코드'
ORDER BY vql_len DESC NULLS FIRST;
```

`vql_len`이 NULL인 `use_yn = 'Y'` 객체가 없어야 합니다. 있으면 파이프라인의 VQL_Info 노드에서 실패합니다.

## 1. 응답 JSON 임시 테이블

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.veeva_json (
    base_dt     varchar,
    object_name varchar,
    resp        varchar
) WITH (format = 'PARQUET');
```

- 관통테스트는 첫 페이지(100건)만 받으므로 객체·날짜당 한 행입니다. 페이지 반복을 붙일 때 `page_no` 컬럼을 추가합니다 ([04_VQL_페이징.md](04_VQL_페이징.md)). 아래 Expand 노드는 `page_no` 컬럼이 있어야 실행됩니다.
- `base_dt`는 REST Stage에서 날짜 변환 함수를 쓸 수 없어 문자열(yyyy-mm-dd)로 둡니다.

## 2. ETL

```
REST_KeepAlive  →  REST_Query  →  Presto (veeva_json)
```

Flow 파라미터 (모두 String): `p_sid`, `p_object`, `p_vql`, `p_base_dt`

객체메타 ETL을 복사해 REST_ObjMeta 자리만 REST_Query로 바꾸면 됩니다.

### REST_KeepAlive

객체메타 ETL과 같습니다.

| 항목 | 값 |
|---|---|
| Method / URL | POST, `https://(Vault 주소)/api/v23.3/keep-alive` |
| Custom header | Authorization = `#p_sid#`, Accept = `application/json` |
| Body | raw, `application/x-www-form-urlencoded`, 내용 `keepalive=1` (본문이 비면 실행 오류) |
| Output 컬럼 | `sid` VarChar = `p_sid`, `ka_status` VarChar = `RESPONSE_BODY.responseStatus` (Nullable 예) |

### REST_Query

| 항목 | 값 |
|---|---|
| Method / URL | POST, `https://(Vault 주소)/api/v23.3/query` |
| Custom header | Authorization Derivation = 입력 링크의 `sid` 컬럼, Accept = `application/json` |
| Body | raw, `application/x-www-form-urlencoded`, 내용 `q=#p_vql#` |
| Response | Text, `application/json` |

Output 컬럼 (모두 Nullable 예):

| 컬럼 | 타입 | Derivation |
|---|---|---|
| base_dt | VarChar(10) | `p_base_dt` |
| object_name | VarChar(200) | `p_object` |
| resp | LongVarChar(1000000) | `JSON.toJson(RESPONSE_BODY)` |

VQL을 인코딩하지 않고 그대로 보냅니다. 지금 VQL에는 공백과 쉼표만 있어서 괜찮습니다. 나중에 WHERE에 `&`, `%`, `+`가 들어가면 Veeva가 잘못 읽으므로, 그때는 VQL_Info에서 인코딩해 넘깁니다.

### 응답이 큰 객체 (record is too big to fit in a block)

필드가 많은 객체는 응답 한 페이지가 128KB를 넘어 REST_Query 출력에서 실패합니다.

```
output of Rest_Query : the record is too big to fit in a block;
the length requested is 197617, the max block length is : 135168
```

Flow의 `{#}` (Add parameters) → 환경 변수에 아래를 추가하고 컴파일합니다.

| 환경 변수 | 값 | 비고 |
|---|---|---|
| `APT_MAX_MSG_SIZE` | 응답보다 큰 값 (예: 4194304) | 이 오류를 실제로 해결한 설정 |
| `APT_DEFAULT_TRANSPORT_BLOCK_SIZE` | 4194304 | 이것만으로는 해결되지 않았음 |
| `APT_MAX_TRANSPORT_BLOCK_SIZE` | 4194304 | |

- 실행 로그 앞부분의 환경 변수 목록에서 값이 적용됐는지 확인합니다. 반영이 안 되면 Job을 다시 만듭니다.
- REST_Query Output과 Presto의 `resp` 컬럼 길이도 응답보다 커야 합니다.
- 값을 크게 잡을수록 링크마다 쓰는 메모리가 늘어나므로 필요한 만큼만 올립니다.

### Presto Stage

| 항목 | 값 |
|---|---|
| Write mode / Table action | Ingest, Append |
| 테이블 | `raw_struct.temp.veeva_json` |
| 이전 SQL | `DELETE FROM raw_struct.temp.veeva_json WHERE base_dt = '#p_base_dt#' AND object_name = '#p_object#'` |

단독 테스트 때는 Job 실행 화면에서 네 파라미터를 모두 넣습니다. `p_sid`는 파이프라인의 Veeva_Auth 노드에서 받은 값을 쓰고 Flow 기본값에 저장하지 않습니다. `p_base_dt`가 비면 이전 SQL은 빈 문자열로 지워서 오류 없이 넘어가니, 꼭 넣습니다.

## 3. 파이프라인

```
Veeva_Auth  →  MetaTable  →  Loop (객체마다, 순차)
                               └ VQL_Info  →  Run DataStage job (VQL ETL)  →  Expand
```

객체메타 파이프라인을 복사해 Loop 안에 VQL_Info 노드와 Expand 노드를 추가하고, Job을 VQL ETL로 바꿉니다.

### 노드 1: Veeva_Auth

객체메타 파이프라인과 같습니다. [veeva_auth.sh](scripts/veeva_auth.sh), 출력 변수 `sid`.

### 노드 2: MetaTable

객체메타 파이프라인과 같습니다. [metatable.sh](scripts/metatable.sh), `SRC_SYS_CD` = `시스템코드`, 출력 변수 `object_list` (List), `base_dt`.

### 노드 3: Loop in sequence

| 항목 | 값 |
|---|---|
| List input | MetaTable의 `object_list` |

### 노드 4: VQL_Info (Loop 안, Run Bash script)

| 항목 | 값 |
|---|---|
| 스크립트 | [vql_info.sh](scripts/vql_info.sh) 내용을 붙여 넣고, 맨 위 인증서 칸만 채우기 |
| 환경 변수 | `PRESTO_URL`, `PRESTO_USER`, `PRESTO_PASSWORD`, `SRC_SYS_CD` = `시스템코드`, `OBJ` = Loop 현재 항목 |
| 출력 변수 | `vql` (String) |
| 하는 일 | 메타 테이블에서 객체의 VQL을 읽어 넘김. 메타에 없거나, 중복이거나, 비었거나, 1900 bytes를 넘으면 실패 |

### 노드 5: Run DataStage job (Loop 안)

| Job 파라미터 | 넣는 값 |
|---|---|
| `p_sid` | Veeva_Auth의 `sid` |
| `p_object` | Loop의 현재 항목 |
| `p_vql` | VQL_Info의 `vql` |
| `p_base_dt` | MetaTable의 `base_dt` |

### 노드 6: Expand (Loop 안, Run Bash script)

| 항목 | 값 |
|---|---|
| 스크립트 | [expand.sh](scripts/expand.sh) 내용을 붙여 넣고, 맨 위 인증서 칸만 채우기 |
| 환경 변수 | `PRESTO_URL`, `PRESTO_USER`, `PRESTO_PASSWORD`, `SRC_SYS_CD` = `시스템코드`, `OBJ` = Loop 현재 항목, `BASE_DT` = MetaTable의 `base_dt` |
| 선택 환경 변수 | `TGT_SCHEMA` (비우면 `SRC_SYS_CD` 를 소문자로 쓴 값), `BTCH_ID` (기본 `pipeline`, 파이프라인 실행 ID 등을 넣어도 됨) |
| 출력 변수 | 없음 |

하는 일:

1. `veeva_json`에서 그 객체·날짜의 모든 페이지가 `SUCCESS`이고, 페이지 건수의 합이 `total`과 같은지 확인합니다. 아니면 적재하지 않고 실패로 끝납니다 (FAILURE를 펼치면 0건이 들어가 성공처럼 보이기 때문). `WARNING`이 와도 멈추므로, 이때는 응답의 `warnings`를 확인합니다.
2. information_schema에서 RAW 테이블 컬럼 순서를 읽습니다 (관리 컬럼 4개 제외).
3. RAW 테이블에서 같은 `base_dt`를 지우고, 응답의 `data` 배열을 펼쳐 넣습니다. 관리 컬럼은 `btch_id` = `BTCH_ID`, `base_dt` = `BASE_DT`, `ld_dtm` = 실행 시각(한국 시각), `src_sys_cd` = `SRC_SYS_CD`입니다.
4. 넣은 건수가 응답 레코드 수와 다르면 실패로 끝납니다.

SQL을 Bash가 그 자리에서 만들어 Presto에 바로 보내므로, 파이프라인 파라미터 한도(2KB)와 상관없이 필드가 많은 객체도 됩니다.

연결: VQL_Info → Run DataStage job → Expand. **두 링크 모두**(VQL_Info → Run DataStage job, Run DataStage job → Expand) 완료(경고 있는 완료 포함)일 때만 가도록 조건을 겁니다. VQL_Info 링크에 조건이 없으면 VQL_Info가 실패해도 빈 VQL로 Job이 실행되어 Veeva가 `Cannot parse the query [null]`을 돌려줍니다. 한 객체가 실패해도 다음 객체로 넘어가게 하려면 세 노드의 오류 정책을 "Continue pipeline on error"로 바꿉니다. 처음에는 메타에서 2~3개만 `use_yn = 'Y'`로 두고 돌립니다.

## 4. 저장 확인

```sql
SELECT object_name,
       json_extract_scalar(resp, '$.responseStatus')               AS status,
       json_extract_scalar(resp, '$.responseDetails.total')        AS total,
       json_array_length(json_extract(resp, '$.data'))             AS rows_in_page,
       json_format(json_extract(resp, '$.errors'))                 AS errors
FROM raw_struct.temp.veeva_json
WHERE base_dt = '2026-12-23'
ORDER BY status, object_name;
```

- `status`가 SUCCESS가 아니면 `errors`를 봅니다. 필드 이름 오류(`INVALID_DATA`, 필드 없음)는 RAW DDL과 Vault 필드가 어긋난 것입니다.
- 세션이 만료되면 Job은 성공해도 `status`가 FAILURE입니다.

메타 대상인데 쌓이지 않은 객체:

```sql
SELECT t.src_tbl,
       CASE WHEN j.object_name IS NULL THEN '미적재'
            ELSE json_extract_scalar(j.resp, '$.responseStatus') END AS result,
       json_format(json_extract(j.resp, '$.errors')) AS errors
FROM raw_struct.temp.temp_tbl_meta t
LEFT JOIN raw_struct.temp.veeva_json j
       ON lower(j.object_name) = lower(t.src_tbl) AND j.base_dt = '2026-12-23'
WHERE lower(t.src_sys_cd) = '시스템코드' AND t.use_yn = 'Y'
  AND (j.object_name IS NULL
       OR coalesce(json_extract_scalar(j.resp, '$.responseStatus'), '') <> 'SUCCESS');
```

## 5. RAW 테이블로 펼치기

처음에는 DBeaver에서 직접 실행해 SQL과 결과를 확인합니다. 파이프라인에서는 Expand 노드([expand.sh](scripts/expand.sh))가 같은 모양의 SQL을 만들어 실행합니다 (`btch_id`, `ld_dtm` 값만 다름).

### 5-1. 펼치기 SQL 만들기

객체마다 `DELETE`와 `INSERT ... SELECT` 문을 뽑습니다. 날짜(`2026-12-23`)는 실행한 기준일로 바꿉니다.

```sql
SELECT table_name,
       'DELETE FROM raw_struct.시스템코드.' || table_name || ' WHERE base_dt = DATE ''2026-12-23'';' AS del_stmt,
       'INSERT INTO raw_struct.시스템코드.' || table_name || chr(10)
       || 'SELECT ''vql_test'', CAST(j.base_dt AS date), CAST(current_timestamp AS timestamp), ''시스템코드'',' || chr(10)
       || array_join(array_agg(
              '    COALESCE(json_extract_scalar(r, ''$["' || column_name || '"]''), '
              || 'NULLIF(json_format(json_extract(r, ''$["' || column_name || '"]'')), ''null''))'
              ORDER BY ordinal_position), ',' || chr(10)) || chr(10)
       || 'FROM raw_struct.temp.veeva_json j' || chr(10)
       || 'CROSS JOIN UNNEST(CAST(json_extract(j.resp, ''$.data'') AS array(json))) AS t(r)' || chr(10)
       || 'WHERE j.object_name = ''' || table_name || ''' AND j.base_dt = ''2026-12-23'';' AS ins_stmt
FROM raw_struct.information_schema.columns
WHERE table_schema = '시스템코드'
  AND column_name NOT IN ('btch_id', 'base_dt', 'ld_dtm', 'src_sys_cd')
GROUP BY table_name
ORDER BY table_name;
```

- 값이 문자열·숫자면 그대로, 배열(picklist 등)이면 JSON 문자열(`["a__c"]`)로 넣습니다. 응답에 없는 필드는 NULL입니다.
- 관리 컬럼은 `btch_id` = `vql_test`, `ld_dtm` = 실행 시각입니다. `current_timestamp`는 세션 시간대(UTC일 수 있음) 기준이라 관통테스트용으로만 씁니다.
- RAW 컬럼 순서와 SELECT 순서가 같아야 합니다. 둘 다 information_schema 순서로 만들었으므로 DDL을 바꾸면 다시 뽑습니다.

### 5-2. 실행과 비교

`del_stmt`, `ins_stmt`를 객체 하나씩 실행하고 건수를 봅니다.

```sql
SELECT count(*) FROM raw_struct.시스템코드.객체명 WHERE base_dt = DATE '2026-12-23';
```

4번의 `rows_in_page`와 건수가 같으면 적재 성공입니다. 이어서 같은 레코드 몇 건을 기존 시스템(EDW) 값과 비교합니다.

## 6. 긴 텍스트가 잘렸는지 확인

`LongText`, `RichText` 필드를 이름만 적어 VQL로 조회하면 **앞 250자만** 옵니다. 0번에서 만든 VQL은 필드 이름만 적으므로 해당합니다. 오류가 나지 않아 건수 비교로는 알 수 없습니다. (이유: [api_knowledge.md](../api_knowledge.md#긴-텍스트-필드는-250자에서-잘립니다))

### 6-1. 긴 텍스트 필드 찾기 (DBeaver)

[02_객체메타_DDL생성.md](02_객체메타_DDL생성.md) 에서 저장한 `veeva_meta_json`을 씁니다. Vault를 다시 호출하지 않습니다.

```sql
SELECT DISTINCT lower(m.object_name) AS object_name,
       lower(json_extract_scalar(t.f, '$.name')) AS field_name,
       json_extract_scalar(t.f, '$.type') AS field_type
FROM raw_struct.temp.veeva_meta_json m
CROSS JOIN UNNEST(CAST(json_extract(m.resp, '$.object.fields') AS array(json))) AS t(f)
WHERE lower(json_extract_scalar(t.f, '$.type')) IN ('longtext', 'richtext')
ORDER BY 1, 2;
```

0행이면 타입 이름이 다른 것일 수 있으니, `WHERE` 줄을 빼고 `field_type`에 어떤 값이 있는지 봅니다.

### 6-2. 적재한 값이 250자에서 끊겼는지 보기 (DBeaver)

6-1에서 나온 객체와 필드를 넣습니다.

```sql
SELECT max(length("필드명")) AS max_len,
       count(CASE WHEN length("필드명") = 250 THEN 1 END) AS cnt_250
FROM raw_struct.시스템코드.객체명
WHERE base_dt = DATE '2026-12-23';
```

`max_len`이 정확히 250이고 `cnt_250`이 1 이상이면 잘린 것입니다.

### 6-3. VQL 고치기

그 필드만 함수로 감쌉니다. 먼저 객체 하나로 시험합니다. 필드가 SELECT 의 맨 마지막이면 뒤에 쉼표가 없으므로 `' 필드명,'` 대신 `' 필드명 FROM'` 으로 찾습니다.

```sql
UPDATE raw_struct.temp.temp_tbl_meta
SET vql = replace(vql, ' 필드명,', ' LONGTEXT(필드명),')
WHERE lower(src_sys_cd) = '시스템코드' AND lower(src_tbl) = '객체명';
```

- 서식(HTML)까지 필요한 `RichText` 필드는 `RICHTEXT(필드명)` 을 씁니다.
- **응답의 이름을 꼭 확인합니다.** Expand 노드는 RAW 컬럼과 같은 이름을 응답에서 찾으므로, 이름이 달라지면 그 컬럼이 NULL로 들어갑니다. 저장된 응답에서 필드 이름 그대로 왔는지 봅니다.

  ```sql
  SELECT map_keys(CAST(json_extract(resp, '$.data[0]') AS map(varchar, json))) AS keys
  FROM raw_struct.temp.veeva_json
  WHERE lower(object_name) = '객체명' AND base_dt = '2026-12-23';
  ```

- 이름이 다르면 `LONGTEXT(필드명) AS 필드명` 으로 바꿔 다시 봅니다. 그래도 안 되면 Expand 노드에서 이름을 맞춰야 합니다.
- 함수를 붙이면 VQL이 길어집니다. 1900 bytes를 넘으면 VQL_Info 노드가 멈춥니다.
- 응답도 커집니다. `record is too big` 오류가 나면 위의 환경 변수를 늘립니다.
