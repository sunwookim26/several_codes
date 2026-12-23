# Veeva 객체 메타 → RAW DDL 만들기

순서:

1. 객체 메타 JSON을 저장할 임시 테이블을 만듭니다 (DBeaver).
2. ETL로 객체 메타를 호출해 JSON 원문을 저장합니다.
3. DBeaver에서 SQL로 DDL 문을 만들어 눈으로 확인합니다.
4. 확인한 DDL을 직접 실행합니다.

카탈로그·스키마 이름(`raw_struct.temp`, `raw_struct.equis`)은 환경에 맞게 바꿉니다.

## 1. 임시 테이블

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.veeva_meta_json (
    base_dt     date,
    object_name varchar,
    resp        varchar
) WITH (format = 'PARQUET');
```

객체 하나당 한 행입니다. 같은 날 다시 돌리면 ETL의 이전 SQL이 지우고 다시 넣습니다.

## 2. ETL

```
REST_Auth  →  REST_ObjMeta  →  Presto (veeva_meta_json)
```

Flow 파라미터 (String): `p_object`, `p_base_dt`

### REST_Auth

지금 만든 것 그대로 씁니다. 출력에 sessionId 컬럼이 있어야 합니다.

### REST_ObjMeta

| 위치 | 항목 | 값 |
|---|---|---|
| Stage > Request | Method | GET |
| Stage > Request | URL | `https://(Vault 주소)/api/v23.3/metadata/vobjects/#p_object#` |
| Stage > Request > Custom headers | Authorization | Derivation: 입력 링크의 sessionId 컬럼 (`<링크명>.<컬럼명>`) |
| Stage > Request > Custom headers | Accept | `application/json` |
| Stage > Response | Body | Text, `application/json` |

Output 컬럼:

| 컬럼 | 타입 | Nullable | Derivation |
|---|---|---|---|
| base_dt | Date | 예 | `StringToDate(p_base_dt, "%yyyy-%mm-%dd")` (안 되면 VarChar로 받고 Presto에서 변환) |
| object_name | VarChar(200) | 예 | `p_object` |
| resp | LongVarChar(1000000) | 예 | `JSON.toJson(RESPONSE_BODY)` |

### Presto Stage

| 항목 | 값 |
|---|---|
| Write mode | Ingest |
| Table action | Append |
| 테이블 | `raw_struct.temp.veeva_meta_json` |
| 이전 SQL | `DELETE FROM raw_struct.temp.veeva_meta_json WHERE base_dt = DATE '#p_base_dt#' AND object_name = '#p_object#'` |

주의: 필드가 아주 많은 객체는 응답이 커서 레코드 블록 한도(기본 128KB)에 걸릴 수 있습니다. 오류가 나면 Job 환경변수 `APT_DEFAULT_TRANSPORT_BLOCK_SIZE`를 키웁니다.

### 파이프라인 연결용 구조 (sessionId를 파라미터로 받기)

```
REST_KeepAlive  →  REST_ObjMeta  →  Presto (veeva_meta_json)
```

Flow 파라미터에 `p_sid` (String)를 추가합니다. 로그인은 파이프라인이 한 번 하고 sessionId를 넘깁니다.

| Stage | 항목 | 값 |
|---|---|---|
| REST_KeepAlive | Method / URL | POST, `https://(Vault 주소)/api/v23.3/keep-alive` |
| REST_KeepAlive | Custom header | Authorization = `#p_sid#` |
| REST_KeepAlive | Output 컬럼 | `sid` VarChar = `p_sid`, `ka_status` VarChar = `RESPONSE_BODY.responseStatus` (Nullable 예) |
| REST_ObjMeta | Custom header | Authorization Derivation = 입력 링크의 `sid` 컬럼 |

- 단독 테스트 때는 `veeva_connect/veeva_auth.sh`로 받은 sessionId를 Job 실행 화면에서 넣습니다. Flow 기본값에 저장하지 않습니다.
- 세션이 만료되어도 Job은 성공하고 resp에 FAILURE가 저장됩니다. 3번 저장 확인 쿼리로 `status`를 확인합니다.

## 3. 저장 확인

```sql
SELECT object_name,
       length(resp)                                       AS resp_len,
       json_extract_scalar(resp, '$.responseStatus')      AS status,
       json_array_length(json_extract(resp, '$.object.fields')) AS field_cnt
FROM raw_struct.temp.veeva_meta_json
WHERE base_dt = DATE '2026-12-23';
```

`status`가 SUCCESS이고 `field_cnt`가 0보다 크면 됩니다. FAILURE면 `$.errors`를 봅니다.

## 4. 필드 목록 펼쳐 보기

```sql
SELECT m.object_name,
       t.ord,
       json_extract_scalar(t.f, '$.name')       AS field_name,
       json_extract_scalar(t.f, '$.type')       AS field_type,
       json_extract_scalar(t.f, '$.max_length') AS max_length,
       json_format(json_extract(t.f, '$.status')) AS status
FROM raw_struct.temp.veeva_meta_json m
CROSS JOIN UNNEST(CAST(json_extract(m.resp, '$.object.fields') AS array(json)))
     WITH ORDINALITY AS t(f, ord)
WHERE m.base_dt = DATE '2026-12-23'
ORDER BY m.object_name, t.ord;
```

## 5. DDL 문 만들기

활성 필드(`status`에 `active__v`)만, Vault 응답 순서대로, 관리 컬럼 4개를 맨 앞에 둡니다. 필드는 모두 varchar입니다.

```sql
WITH f AS (
    SELECT m.object_name,
           t.ord,
           json_extract_scalar(t.f, '$.name') AS field_name,
           TRY_CAST(json_extract(t.f, '$.status') AS array(varchar)) AS status
    FROM raw_struct.temp.veeva_meta_json m
    CROSS JOIN UNNEST(CAST(json_extract(m.resp, '$.object.fields') AS array(json)))
         WITH ORDINALITY AS t(f, ord)
    WHERE m.base_dt = DATE '2026-12-23'
)
SELECT object_name,
       count(*) AS field_cnt,
       'CREATE TABLE raw_struct.equis.' || lower(object_name) || ' (' || chr(10)
       || '    btch_id varchar,'    || chr(10)
       || '    base_dt date,'       || chr(10)
       || '    ld_dtm timestamp,'   || chr(10)
       || '    src_sys_cd varchar,' || chr(10)
       || array_join(array_agg('    "' || lower(field_name) || '" varchar' ORDER BY ord), ',' || chr(10))
       || chr(10) || ') WITH (format = ''PARQUET'', partitioning = ARRAY[''base_dt''])' AS ddl
FROM f
WHERE contains(coalesce(status, ARRAY[]), 'active__v')
GROUP BY object_name
ORDER BY object_name;
```

DBeaver 결과에서 `ddl` 칸을 더블클릭하거나 값 보기(Shift+Enter)로 열면 줄바꿈된 문장이 보입니다. 확인한 뒤 복사해 실행합니다.

확인할 것:

- `field_cnt`가 Vault 화면의 필드 수와 비슷한지
- 필드명에 이상한 문자나 중복이 없는지
- `status`가 비어 있는 필드가 있으면 4번 쿼리로 따로 봅니다 (빠진 필드).
- 이미 같은 이름의 RAW 테이블이 있으면 실행하지 말고 컬럼을 비교합니다.
