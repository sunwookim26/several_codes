# VQL 페이징 처리 (next_page)

VQL 응답의 레코드가 `PAGESIZE`보다 많으면 Veeva는 첫 페이지만 돌려주고 `responseDetails.next_page`에 다음 페이지 주소를 넣어 줍니다. REST_Query에서 페이지 반복을 켜서 `next_page`가 없어질 때까지 이어서 호출합니다.

- Veeva 권장 방식입니다 (`PAGEOFFSET`으로 직접 나누는 것보다 `next_page` 사용 권장).
- `next_page` 주소는 **POST**로 호출합니다.
- `next_page`는 처음 조회 또는 마지막 페이지 호출 후 72시간 유효합니다 (보장되지는 않음). 한 Job 안에서 이어서 부르면 문제없습니다.
- workflow(레거시), events, users는 `next_page` 없이 한 페이지에 전부 돌려줍니다.
- 필드가 많거나 긴 텍스트가 있으면 Vault가 페이지 크기를 스스로 줄일 수 있습니다. 그래서 레코드 수가 아니라 **`next_page` 유무로 멈춥니다.**

## 구조

노드는 추가하지 않습니다. REST_Query 하나에서 페이지를 반복하고, 페이지마다 한 행씩 내보냅니다.

```
Presto(vql) → REST_KeepAlive → REST_Query(페이지 반복) → Presto(veeva_json)
```

10,000건을 `PAGESIZE 1000`으로 받으면 `veeva_json`에 10행이 쌓입니다.

## 1. veeva_json에 page_no 추가 (DBeaver)

```sql
ALTER TABLE raw_struct.temp.veeva_json ADD COLUMN page_no integer;
```

## 2. VQL의 PAGESIZE를 1000으로

메타의 `vql`을 쓰는 경우:

```sql
UPDATE raw_struct.temp.temp_tbl_meta
SET vql = replace(vql, 'PAGESIZE 100', 'PAGESIZE 1000')
WHERE lower(src_sys_cd) = 'equis';
```

ETL 첫 Presto 노드에서 information_schema로 VQL을 만드는 경우에는 그 SQL의 `PAGESIZE 100`을 `PAGESIZE 1000`으로 바꿉니다.

## 3. REST_Query: Control 탭에서 페이지 반복 켜기

| 항목 | 값 |
|---|---|
| Pagination | 켬 |
| Pagination condition | `RESPONSE_BODY.responseDetails.next_page != null` |

이 조건은 종료 조건이 아니라 **참인 동안 계속하는 조건**입니다. `next_page`가 있는 동안 계속 호출합니다.

## 4. REST_Query: URL을 식으로 바꾸기

첫 호출은 `/query`로, 두 번째부터는 응답의 `next_page` 주소로 보냅니다. URL 칸의 **Use expression을 켜고** 아래를 넣습니다.

```
ITERATION == 1 ? "https://(Vault 주소)/api/v23.3/query" : "https://(Vault 주소)" + RESPONSE_BODY.responseDetails.next_page
```

- `(Vault 주소)`는 실제 호스트로 바꿉니다 (지금 URL에서 `/api/v23.3/query`를 뺀 앞부분).
- 주소 글자는 큰따옴표로 감싸고, `ITERATION`과 `RESPONSE_BODY...`는 따옴표 없이 씁니다.
- `next_page`는 `/api/v23.3/query/...`처럼 경로만 오므로 앞에 호스트를 붙입니다.
- `ITERATION`은 예시 이름입니다. 식 편집기의 Built-in variables에서 반복 번호 변수의 실제 이름을 골라 바꿉니다.
- Method는 POST 그대로 둡니다.

URL 칸에 Use expression이 없으면 Control 탭에 "다음 요청 URL" 같은 칸이 있는지 봅니다. 있으면 URL 칸은 지금 주소 그대로 두고, 그 칸에 `"https://(Vault 주소)" + RESPONSE_BODY.responseDetails.next_page`만 넣습니다.

## 5. REST_Query: 본문

두 번째 페이지부터는 `q`를 보내지 않습니다. 본문 text(Use expression 켬)를 아래로 바꿉니다.

```
ITERATION == 1 ? "q=" + <링크명>.vql : "page=1"
```

- `next_page` 주소에 이미 조회와 페이지 정보가 들어 있어 두 번째 페이지부터는 `q`가 필요 없습니다.
- `q`를 계속 보내면 Veeva가 무시할지, 오류를 낼지, 새 조회로 받아 1페이지를 계속 돌려줄지 알 수 없습니다. 마지막 경우는 같은 데이터가 끝없이 쌓이므로 처음부터 뺍니다.
- `page=1`은 의미 없는 값입니다. 본문을 비우면 실행 오류(`okhttp3 ... body`)가 나서 넣어 둡니다.
- 3페이지 테스트에서 페이지마다 `resp` 내용이 다른지 꼭 확인합니다.

## 6. REST_Query: Output

| 컬럼 | 타입 | Derivation | 비고 |
|---|---|---|---|
| base_dt | VarChar(10) | `p_base_dt` | 그대로 |
| object_name | VarChar(200) | `p_object` | 그대로 |
| resp | LongVarChar(10000000) | `JSON.toJson(RESPONSE_BODY)` | 길이를 늘림. 1,000건 한 페이지가 1MB를 넘을 수 있음 |
| page_no | Integer | 반복 번호 변수 (`ITERATION`) | 추가 |

Presto(veeva_json)로 가는 컬럼 순서를 테이블과 같게 `base_dt, object_name, resp, page_no`로 맞춥니다. Ingest는 위치로 붙습니다.

Presto Stage의 이전 SQL(DELETE)은 그대로 둡니다. 객체·날짜 단위로 지우므로 페이지가 몇 개든 다 지워집니다.

## 7. 환경 변수

Flow `{#}` → 환경 변수:

| 환경 변수 | 값 |
|---|---|
| `APT_MAX_MSG_SIZE` | 10485760 |
| `APT_DEFAULT_TRANSPORT_BLOCK_SIZE` | 10485760 |

필드가 많은 객체가 100건에 약 197KB였으므로 1,000건이면 약 2MB입니다. 10MB면 충분합니다.

## 8. 확인 순서

1. 처음에는 Pagination condition을 3페이지까지만 돌게 합니다.

   ```
   RESPONSE_BODY.responseDetails.next_page != null && ITERATION < 3
   ```

2. REST_Query 뒤에 Peek을 붙여 `page_no`가 1, 2, 3으로 나오는지, `resp`가 페이지마다 다른지 봅니다.
3. 맞으면 `&& ITERATION < 3`을 지우고 끝까지 돌립니다.
4. 페이지 수와 건수를 확인합니다.

   ```sql
   SELECT object_name,
          count(*) AS pages,
          sum(json_array_length(json_extract(resp, '$.data'))) AS rows_sum,
          max(json_extract_scalar(resp, '$.responseDetails.total')) AS total
   FROM raw_struct.temp.veeva_json
   WHERE base_dt = '2026-12-24'
   GROUP BY object_name
   ORDER BY object_name;
   ```

   `rows_sum`과 `total`이 같으면 끝까지 다 받은 것입니다.

5. 페이지 중 FAILURE가 있는지 봅니다.

   ```sql
   SELECT object_name, page_no,
          json_extract_scalar(resp, '$.responseStatus') AS status,
          json_format(json_extract(resp, '$.errors')) AS errors
   FROM raw_struct.temp.veeva_json
   WHERE base_dt = '2026-12-24'
     AND coalesce(json_extract_scalar(resp, '$.responseStatus'), '') <> 'SUCCESS';
   ```

## 9. 최대 페이지 수

전체 적재에서는 페이지 수를 제한하지 않습니다. 잘리면 데이터가 빠집니다. 무한 반복만 막도록 넉넉한 상한을 둡니다.

```
RESPONSE_BODY.responseDetails.next_page != null && ITERATION < 1000
```

`PAGESIZE 1000`이면 100만 건까지입니다.

## 10. Expand 수정 필요

지금 [expand.sh](expand.sh)는 같은 객체·날짜 행이 2개 이상이면 실패합니다. 페이지 반복이 확인되면 아래처럼 고쳐야 합니다.

- 행이 여러 개여도 통과, 대신 **모든 페이지가 SUCCESS**인지 확인
- 건수 비교를 페이지 합계(`rows_sum`)와 비교
- INSERT는 지금 SQL 그대로 (객체·날짜 조건으로 모든 페이지를 UNNEST)
