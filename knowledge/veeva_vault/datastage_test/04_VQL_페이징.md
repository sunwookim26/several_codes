# 4. VQL 페이징 처리 (next_page)

VQL 응답의 레코드가 `PAGESIZE`보다 많으면 Veeva는 첫 페이지만 돌려주고 `responseDetails.next_page`에 다음 페이지 주소를 넣어 줍니다. REST_Query에서 페이지 반복을 켜서 `next_page`가 없어질 때까지 이어서 호출하고, 페이지마다 한 행씩 `veeva_json`에 쌓습니다.

## 0. 사전 작업 준비

### 0-1. veeva_json에 page_no 추가 (DBeaver)

```sql
ALTER TABLE raw_struct.temp.veeva_json ADD COLUMN page_no integer;
```

### 0-2. PAGESIZE 조절

VQL 끝의 `PAGESIZE`로 한 페이지에 받을 레코드 수를 조절합니다. 예시는 1000으로 바꾸는 경우입니다.

메타의 `vql`을 쓰는 경우 (`시스템코드` 는 메타 테이블에 넣은 값으로):

```sql
UPDATE raw_struct.temp.temp_tbl_meta
SET vql = replace(vql, 'PAGESIZE 100', 'PAGESIZE 1000')
WHERE lower(src_sys_cd) = '시스템코드';
```

ETL 첫 Presto 노드에서 information_schema로 VQL을 만드는 경우에는 그 SQL의 `PAGESIZE` 값을 바꿉니다.

## 1. REST_Query: Control 탭

| 항목 | 값 |
|---|---|
| Pagination | 켬 |
| Pagination condition | `RESPONSE_BODY.responseDetails.next_page != null` |
| Data output control | **Output per iteration** |

- Pagination condition은 종료 조건이 아니라 **참인 동안 계속하는 조건**입니다. `next_page`가 있는 동안 계속 호출합니다.
- Data output control이 기본값(Output when request complete)이면 반복이 끝난 뒤 한 번만 출력되어 **마지막 페이지만 저장**됩니다.

## 2. REST_Query: URL

URL 칸의 **Use expression을 켜고** 아래를 넣습니다.

```
ITERATION > 1 ? "https://(Vault 주소)" + RESPONSE_BODY.responseDetails.next_page : "https://(Vault 주소)/api/v23.3/query"
```

- `(Vault 주소)`는 호스트만 넣습니다 (`https://` 뒤부터 `.com`까지, `/api` 없이).
- `next_page`는 `/api/v23.3/query/...`처럼 경로로 오므로 앞에 호스트만 붙입니다.
- 주소 글자는 큰따옴표로 감싸고, `ITERATION`과 `RESPONSE_BODY...`는 따옴표 없이 씁니다.
- `ITERATION`은 식 편집기의 Built-in variables에서 골라 넣습니다. **첫 호출이 1**입니다 (오류 메시지의 `request 0`은 내부 요청 번호라 다름).
- Method는 POST 그대로 둡니다.
- Use expression을 켜지 않으면 식이 글자 그대로 주소가 되어 `URL defined in request 0 is invalid` 오류가 납니다.
- 첫 호출에서 앞쪽 식이 선택되면 주소가 호스트만 남아 `Error code:405`가 납니다.

## 3. REST_Query: 본문

**본문은 무조건 지금 식 그대로 둡니다.** 페이지마다 바꾸지 않습니다.

```
"q=" + <링크명>.vql
```

두 번째 페이지부터 같은 `q`를 다시 보내도 Veeva는 무시하고 `next_page`의 다음 페이지를 줍니다 (실환경 확인). 본문을 비우면 실행 오류(`okhttp3 ... body`)가 날 수 있습니다.

## 4. REST_Query: Output

| 컬럼 | 타입 | Derivation | 비고 |
|---|---|---|---|
| base_dt | VarChar(10) | `p_base_dt` | 그대로 |
| object_name | VarChar(200) | `p_object` | 그대로 |
| resp | LongVarChar(10000000) | `JSON.toJson(RESPONSE_BODY)` | 길이를 늘림. 1,000건 한 페이지가 1MB를 넘을 수 있음 |
| page_no | Integer | `ITERATION` | 추가 |

- `page_no`의 Derivation은 직접 타이핑하지 말고 **식 편집기(Expression)의 Built-in variables에서 `ITERATION`을 골라** 넣습니다. 1부터 들어갑니다.
- Presto(veeva_json)로 가는 컬럼 순서를 테이블과 같게 `base_dt, object_name, resp, page_no`로 맞춥니다. Ingest는 위치로 붙습니다.
- Presto Stage의 이전 SQL(DELETE)은 그대로 둡니다. 객체·날짜 단위로 지우므로 페이지가 몇 개든 다 지워집니다.

## 5. 환경 변수

Flow `{#}` → 환경 변수:

| 환경 변수 | 값 |
|---|---|
| `APT_MAX_MSG_SIZE` | 10485760 |
| `APT_DEFAULT_TRANSPORT_BLOCK_SIZE` | 10485760 |

필드가 많은 객체가 100건에 약 197KB였으므로 1,000건이면 약 2MB입니다. 10MB면 충분합니다. `PAGESIZE`를 더 키우면 이 값과 `resp` 길이도 함께 늘립니다.

## 비고

### PAGESIZE를 넣지 않으면

VQL에 `PAGESIZE`가 없으면 기본값이 적용됩니다.

| 대상 | 기본 페이지 크기 |
|---|---|
| Vault 객체 | 1000 |
| 문서(documents) | 200 |
| 하위 쿼리 대상 | 250 |

- 문서에 최댓값은 따로 적혀 있지 않습니다.
- 필드가 많거나 긴 텍스트(Rich Text, Long Text)가 있으면 Vault가 페이지 크기를 스스로 줄일 수 있고, 이건 설정할 수 없습니다. 그래서 레코드 수가 아니라 `next_page` 유무로 멈춥니다.

### next_page

- Veeva 권장 방식입니다 (`PAGEOFFSET`으로 직접 나누는 것보다 `next_page`/`previous_page` 사용 권장).
- `next_page` 주소는 **POST**로 호출합니다.
- 처음 조회 또는 마지막 페이지 호출 후 72시간 유효합니다. 시스템 점검 등으로 끊길 수 있어 보장되지는 않습니다.

### 다른 페이징 방법: PAGEOFFSET

`next_page` 대신 VQL에 `PAGEOFFSET`을 붙여 몇 번째 레코드부터 받을지 직접 지정할 수 있습니다.

```
SELECT ... FROM 객체 PAGESIZE 1000 PAGEOFFSET 0      -- 1~1000번째
SELECT ... FROM 객체 PAGESIZE 1000 PAGEOFFSET 1000   -- 1001~2000번째
```

- 호출마다 새로 조회하므로 페이지 사이에 데이터가 바뀌면 빠지거나 겹칠 수 있습니다.
- 몇 번 호출할지(오프셋 계산)를 직접 관리해야 합니다.
- workflow(레거시), events, users는 `next_page` 없이 한 페이지에 결과를 전부 돌려주므로, 이 대상을 나눠 받을 때는 `PAGEOFFSET`을 씁니다.
