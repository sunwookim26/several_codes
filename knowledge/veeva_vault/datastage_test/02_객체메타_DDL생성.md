# 2. 객체 메타 조회 → RAW DDL 만들기

순서:

1. 객체 메타 JSON을 저장할 임시 테이블을 만듭니다 (DBeaver).
2. ETL로 객체 메타를 호출해 JSON 원문을 저장합니다.
3. DBeaver에서 SQL로 DDL 문을 만들어 눈으로 확인합니다.
4. 확인한 DDL을 직접 실행합니다.

카탈로그·스키마 이름(`raw_struct.temp`, `raw_struct.시스템코드`)은 환경에 맞게 바꿉니다. `시스템코드` 는 메타 테이블에 넣은 시스템 코드(소문자)로 바꿉니다.

## 1. 임시 테이블

```sql
CREATE TABLE IF NOT EXISTS raw_struct.temp.veeva_meta_json (
    base_dt     date,
    object_name varchar,
    resp        varchar
) WITH (format = 'PARQUET');
```

객체 하나당 한 행입니다. 같은 객체를 다시 돌리기 전에는 그 행을 지웁니다.

## 2. ETL

```
REST_Auth  →  REST_ObjMeta  →  Presto (veeva_meta_json)
```

Flow 파라미터 (String): `p_object`, `p_base_dt`

### REST_Auth

[api_knowledge.md](../api_knowledge.md#2-1-datastage-rest-노드에서-연결) 의 2-1에 있는 REST_Auth 노드를 그대로 씁니다. 출력에 sessionId 컬럼이 있어야 합니다.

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
| 이전 SQL | 비워 둠. 같은 객체를 다시 돌리기 전에 DBeaver에서 그 객체 행을 지움 (중복되면 DDL 컬럼이 두 번 나옴) |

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

- 단독 테스트 때는 파이프라인의 Veeva_Auth 노드에서 받은 sessionId를 Job 실행 화면에서 넣습니다. Flow 기본값에 저장하지 않습니다.
- 세션이 만료되어도 Job은 성공하고 resp에 FAILURE가 저장됩니다. 3번 저장 확인 쿼리로 `status`를 확인합니다.

## 2-2. 파이프라인 설정

```
Veeva_Auth  →  MetaTable  →  Loop (객체마다, 순차)  →  Run DataStage job (객체 메타 ETL)
```

ETL은 위 "파이프라인 연결용 구조"(REST_KeepAlive → REST_ObjMeta → Presto)를 씁니다.

### 메타 테이블에 객체 넣기 (DBeaver)

```sql
INSERT INTO raw_struct.temp.temp_tbl_meta (src_sys_cd, src_tbl, use_yn)
VALUES ('시스템코드', '객체명1', 'Y'),
       ('시스템코드', '객체명2', 'Y');
```

메타 테이블에 다른 필수 컬럼이 있으면 함께 넣습니다. 처음에는 2~3개만 Y로 둡니다.

### 노드 1: Veeva_Auth (Run Bash script)

| 항목 | 값 |
|---|---|
| 스크립트 | [veeva_auth.sh](scripts/veeva_auth.sh) 내용을 붙여 넣기 |
| 환경 변수 | `VEEVA_HOST` (https:// 없이), `VEEVA_USER`, `VEEVA_PASSWORD` |
| 출력 변수 | `sid` (String) |
| 하는 일 | 로그인 1회, sessionId를 `sid`로 넘김 |

비밀번호는 스크립트에 쓰지 않습니다. 파이프라인 파라미터로 실행할 때 넣거나, 허용된 보안 방식(시크릿 등)으로 넘깁니다. `VEEVA_PASSWORD`에 파일 경로가 들어오면 파일 내용을 읽습니다.

### 노드 2: MetaTable (Run Bash script)

| 항목 | 값 |
|---|---|
| 스크립트 | [metatable.sh](scripts/metatable.sh) 내용을 붙여 넣고, 맨 위 인증서 칸만 채우기 |
| 환경 변수 | `PRESTO_URL`, `PRESTO_USER`, `PRESTO_PASSWORD`, `SRC_SYS_CD` = `시스템코드` |
| 출력 변수 | `object_list` (List), `base_dt` (String) |
| 하는 일 | 메타 테이블에서 `use_yn = 'Y'`인 객체 목록과 한국 날짜 기준일을 넘김 |

DB 원천 파이프라인의 MetaTable 노드와 같은 코드이고, 출력 변수 이름만 `object_list`입니다. `SRC_SYS_CD`는 대소문자를 구분하지 않습니다.

### 노드 3: Loop in sequence

| 항목 | 값 |
|---|---|
| List input | MetaTable의 `object_list` |
| 하는 일 | 객체를 하나씩 꺼내 안쪽 노드를 반복 |

### 노드 4: Run DataStage job (Loop 안)

| Job 파라미터 | 넣는 값 |
|---|---|
| `p_sid` | Veeva_Auth의 `sid` |
| `p_object` | Loop의 현재 항목 |
| `p_base_dt` | MetaTable의 `base_dt` |

연결 순서는 Veeva_Auth → MetaTable → Loop입니다. 객체가 몇 개뿐이면 세션 확인 노드와 실패 기록 노드는 빼도 됩니다.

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
       'CREATE TABLE raw_struct.시스템코드.' || lower(object_name) || ' (' || chr(10)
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
