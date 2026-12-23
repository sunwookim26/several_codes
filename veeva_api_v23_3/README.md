# Veeva Vault API v23.3 — 인증 · 조회 정리

수집 구조를 설계하기 위해 Vault API **v23.3** 문서에서 인증과 데이터 조회에 필요한 API만 정리했습니다.
모든 경로의 `{version}`은 `v23.3`, 호스트는 `https://{Vault주소}` 입니다.

원문: https://general.veevavault.dev/vault-api/api-reference/23.3

응답이 길어 Peek으로 보기 어려울 때: [응답_저장_조회.md](응답_저장_조회.md) (Iceberg에 저장 후 DBeaver SQL로 조회)

## 한눈에 보기

| 구분 | API | 메서드 · 경로 | 용도 |
|---|---|---|---|
| 인증 | User Name and Password | `POST /api/{version}/auth` | 로그인 → `sessionId` |
| 인증 | Session Keep Alive | `POST /api/{version}/keep-alive` | 세션 연장 (+ 유효 확인) |
| 인증 | Validate Session User | `GET /api/{version}/objects/users/me` | 세션 사용자 확인 (연장 안 됨) |
| 인증 | Retrieve API Versions | `GET /api/` | 지원 API 버전 목록 |
| 메타 | Retrieve Object Collection | `GET /api/{version}/metadata/vobjects` | 객체 **목록** (테이블 목록) |
| 메타 | Retrieve Object Metadata | `GET /api/{version}/metadata/vobjects/{object}` | 객체 하나의 정의 + **필드 전체** (컬럼 정의) |
| 메타 | Retrieve Object Field Metadata | `GET /api/{version}/metadata/vobjects/{object}/fields/{field}` | 필드 **하나**의 정의 |
| 데이터 | Retrieve Object Record Collection | `GET /api/{version}/vobjects/{object}` | 레코드 여러 건 (`SELECT`) |
| 데이터 | Retrieve Object Record | `GET /api/{version}/vobjects/{object}/{id}` | 레코드 1건, 필드 전체 |
| 데이터 | Retrieve Deleted Object Record ID | `GET /api/{version}/objects/deletions/vobjects/{object}` | 최근 30일 삭제된 레코드 ID |
| 데이터 | VQL Query | `POST /api/{version}/query` | 조건·증분 조회 (비교용) |

DB로 비유하면: `metadata/vobjects` = 테이블 목록, `metadata/vobjects/{object}` = 컬럼 정의, `vobjects/{object}` = 데이터 조회.

공통 헤더 (로그인 제외):

```text
Authorization: {sessionId}
Accept: application/json
```

---

## 1. 인증

### 1-1. User Name and Password — 로그인

`POST /api/{version}/auth`

| 구분 | 이름 | 설명 |
|---|---|---|
| 헤더 | `Content-Type` | `application/x-www-form-urlencoded` (또는 `multipart/form-data`) |
| 헤더 | `Accept` | `application/json` |
| 본문 | `username` (필수) | Vault 사용자 이름 |
| 본문 | `password` (필수) | 비밀번호 |
| 본문 | `vaultDNS` (선택) | 지정하면 주소의 Vault 대신 이 Vault로 세션 발급 |

```bash
curl -X POST "https://{Vault주소}/api/v23.3/auth" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -H "Accept: application/json" \
  --data-urlencode "username={아이디}" \
  --data-urlencode "password={비밀번호}"
```

응답:

| 필드 | 설명 |
|---|---|
| `responseStatus` | `SUCCESS` / `FAILURE` |
| `sessionId` | 이후 모든 호출의 `Authorization` 헤더 값 |
| `userId` | 사용자 숫자 ID |
| `vaultIds` | 이 사용자가 접근할 수 있는 Vault 목록 (`id`, `name`, `url`) |
| `vaultId` | 이 세션이 묶인 Vault ID |

주의:

- 지정한 Vault에 권한이 없으면 실패가 아니라 **다른 Vault(마지막 로그인 Vault 등)로 세션이 발급될 수 있음** → 응답의 `vaultId`가 의도한 Vault인지 확인 권장
- 로그인 버전(`v23.3`)과 이후 호출 버전이 같을 필요는 없음
- 로그인 호출은 **별도 버스트 제한(1분 단위)** 이 있고, 넘으면 **실패** → 테이블(객체)마다 로그인하지 말 것

### 1-2. Session Keep Alive — 세션 연장

`POST /api/{version}/keep-alive` (본문 없음)

```bash
curl -X POST "https://{Vault주소}/api/v23.3/keep-alive" \
  -H "Authorization: {sessionId}" -H "Accept: application/json"
```

- 성공: `{"responseStatus": "SUCCESS"}`
- 세션이 끊겼으면 실패 응답 → **세션 확인 + 연장을 한 번에** 할 수 있음

### 1-3. Validate Session User — 세션 사용자 확인

`GET /api/{version}/objects/users/me`

- 현재 세션의 사용자 정보(`user_name__v`, `user_email__v`, `id`, `security_profile__v` 등)
- 세션이 무효면 `INVALID_SESSION_ID` 오류
- **세션을 연장하지 않음** (문서에 명시. 연장은 Keep Alive)
- 선택 파라미터: `exclude_vault_membership`, `exclude_app_licensing` (기본 `true`)

→ 세션 확인 용도로는 Keep Alive가 적합. 이 API는 "누구 세션인지" 확인할 때만.

### 1-4. Retrieve API Versions

`GET /api/` — 지원하는 API 버전과 버전별 기본 URL 목록. 마지막 버전은 Beta일 수 있음.

### 1-5. 세션 규칙

| 항목 | 내용 |
|---|---|
| 비활성 유지 시간 | Vault 관리자가 설정. 이 시간 안에 UI·API 활동이 있으면 유지 |
| 최대 유지 시간 | **48시간 고정** (활동이 있어도 48시간 후 만료) |
| 강제 만료 | 비밀번호 변경, 계정 비활성화 등 보안 변경 시 |
| 권장 | 로그인 한 번으로 받은 `sessionId`를 최대한 재사용 |

v23.3 인증 문서 목록에는 세션 종료(End Session) API가 없습니다.

### 1-6. 호출 제한

| 제한 | 단위 | 넘으면 |
|---|---|---|
| 일반 API 버스트 | 5분 | 이후 호출이 지연됨 (실패하지 않음) |
| 로그인(`/auth`) 버스트 | 1분, 사용자·도메인 기준 | **실패** |
| 일일 제한 | 없음 (v21.1부터 미적용) | — |

정확한 한도는 Vault마다 다름 → 응답 헤더(남은 호출 수)나 Vault의 API Usage Logs로 확인.

---

## 2. 메타데이터 조회

### 2-1. Retrieve Object Collection — 객체 목록

`GET /api/{version}/metadata/vobjects`

- Vault의 표준·사용자 정의 객체 전체 요약 (**데이터 아님**)
- 객체별: `name`, `label`, `label_plural`, `prefix`, `source`, `status`(예: `active__v`), `configuration_state` 등
- `loc=true`: `label`, `label_plural`의 번역 문자열 추가 (필드·데이터와 무관)

용도: 수집 대상 객체 목록 만들기, 메타 테이블과 비교

### 2-2. Retrieve Object Metadata — 객체 정의 + 필드 전체

`GET /api/{version}/metadata/vobjects/{object_name}`

- 객체 속성: `name`, `label`, `status`, `object_class`, `auditable`, `relationships`, `fields` 등
- **필드 속성** (`fields` 배열의 각 항목):

| 속성 | 의미 | 적재 관점 |
|---|---|---|
| `name` | 필드 이름 (`name__v`, `xxx__c`) | `fields=` 목록과 Iceberg 컬럼 이름 |
| `label` | 화면 표시 이름 | — |
| `type` | 필드 타입 (`ID`, Text, Number, Date 등) | Iceberg 타입 결정 |
| `required` | 필수 입력 여부 | `false`면 빈 값 가능 (DDL은 NULL 허용) |
| `status` | 상태 배열 (예: `active__v`) | **활성 여부는 여기로 판단** |
| `editable`, `no_copy`, `list_column`, `facetable`, `order` | 화면·편집 동작 | 적재와 무관 |
| `lookup_relationship_name`, `lookup_source_field` | 참조(Lookup) 필드 정보 | 참조 필드 구분 |

- 비활성 필드가 응답에서 빠지는지는 문서에 명시 없음 → `status`에 `active__v`가 있는 필드만 쓰는 것이 안전
- 같은 객체의 필드를 하나씩 조회하려고 2-3을 반복하지 말고, 이 API 한 번으로 전체를 받음

### 2-3. Retrieve Object Field Metadata — 필드 하나

`GET /api/{version}/metadata/vobjects/{object_name}/fields/{field_name}`

- 필드 하나의 상세: `name`, `type`, `required`, `max_length`, `unique`, `encrypted`, `status`, `value_format`, `sequential_naming`, lookup 정보 등
- 특정 필드만 자세히 볼 때 사용 (필드 수만큼 호출하면 호출 제한만 소모)

---

## 3. 데이터 조회

### 3-1. Retrieve Object Record Collection — 레코드 여러 건 (기본 수집 API)

`GET /api/{version}/vobjects/{object_name}`

| 파라미터 | 설명 |
|---|---|
| `fields` | 가져올 필드 목록 (쉼표 구분). **없으면 `id`, `name__v`만 옴** |
| `limit` | 페이지당 건수. **기본·최대 200** (200 넘는 값은 무시) |
| `offset` | 시작 위치 (`offset=201` → 201번째부터). 전체 건수를 넘으면 빈 결과 |
| `sort` | 정렬 (예: `name__v desc`) |

```bash
curl -G "https://{Vault주소}/api/v23.3/vobjects/product__v" \
  -H "Authorization: {sessionId}" -H "Accept: application/json" \
  --data-urlencode "fields=id,name__v,external_id__v" \
  --data-urlencode "limit=200" \
  --data-urlencode "offset=0"
```

응답:

| 위치 | 내용 |
|---|---|
| `responseDetails.total` | 전체 건수 |
| `responseDetails.limit`, `offset` | 이번 페이지 기준 |
| `responseDetails.next_page`, `previous_page` | 다음·이전 페이지 URL (페이지가 더 있을 때만) |
| `responseDetails.object` | 객체 정보 (`configuration_state`: `STEADY_STATE` / `IN_DEPLOYMENT`) |
| `data` | 레코드 배열 (`id`, `name__v` + 요청한 필드) |

페이지 처리:

- 방법 1: `next_page` URL을 그대로 호출, 없어질 때까지 반복
- 방법 2: `offset`을 200씩 늘려 `total`까지 반복
- `next_page`/`previous_page` URL은 **조회 후 약 15분만 유효** → 페이지 사이에 오래 쉬지 않기
- 조건(WHERE) 필터가 없음 → **증분 조회 불가, 매번 전체 조회**
- 호출 수 = `total / 200` (10만 건 → 500회)

### 3-2. Retrieve Object Record — 레코드 1건

`GET /api/{version}/vobjects/{object_name}/{object_record_id}`

- 그 레코드의 **필드 전체**를 돌려줌 (여러 건 API와 다름)
- 수집용이 아니라 특정 레코드 확인·필드 구성 확인용

### 3-3. Retrieve Deleted Object Record ID — 삭제된 레코드

`GET /api/{version}/objects/deletions/vobjects/{object_name}`

| 파라미터 | 설명 |
|---|---|
| `start_date`, `end_date` | 조회 기간 (UTC, `YYYY-MM-DDTHH:MM:SSZ`), 최근 30일 이내 |
| `limit` | 0~5000, 기본 1000 |
| `offset` | 기본 0 |

- 응답 `data`: `id`, `date_deleted`
- **삭제 후 30일까지만** 조회 가능
- 용도: 증분 적재(BRONZE)에서 원천 삭제 반영. 30일 안에 최소 한 번은 수집해야 놓치지 않음

### 3-4. VQL Query (비교용)

`POST /api/{version}/query`, 본문 `q={VQL}`

| 항목 | 내용 |
|---|---|
| 헤더 | `Content-Type: application/x-www-form-urlencoded`, 선택 `X-VaultAPI-DescribeQuery: true` (필드 메타데이터 포함) |
| 쿼리 길이 | 최대 50,000자, **URL이 아니라 본문으로** 보낼 것 |
| 페이지 | `responseDetails`에 `pagesize`(예시 기본 1000), `pageoffset`, `size`, `total`, `next_page` |
| 조건 | `WHERE modified_date__v > '...'` 같은 조건 가능 → **증분 조회 가능** |

---

## 4. Object API vs VQL

| 항목 | Object Record Collection | VQL |
|---|---|---|
| 버전 고정 | URL의 `v23.3` | URL의 `v23.3` (동일) |
| 필드 지정 | `fields=` (URL, 길어질 수 있음) | `SELECT 필드...` (본문, 50,000자) |
| 페이지당 건수 | 최대 200 | 기본 1000 (조정 가능) |
| 조건·증분 | 불가 (전체 조회) | 가능 |
| 10만 건 호출 수 | 약 500 | 약 100 |
| 시연·소량 객체 | 적합 | 적합 |
| 대량·증분 | 부적합 | 적합 |

---

## 5. 구조 설계 시 고려할 점

| 주제 | 정리 |
|---|---|
| 로그인 | 배치당 한 번 (Loop 밖). 객체마다 로그인하면 로그인 버스트 제한에 걸려 실패 |
| 세션 유지 | Loop 회차마다 Keep Alive → 실패 시 재로그인. Validate Session User는 연장이 안 되므로 쓰지 않음 |
| 세션 전달 | 회차를 넘어 새 `sessionId`를 쓰려면 파이프라인 사용자 변수(Set user variables)에 저장 |
| 필드 목록 | Object Metadata로 활성(`active__v`) 필드만 골라 `fields=` 구성. Iceberg DDL 컬럼과 같은 순서 |
| 페이지 | `next_page` 반복, 15분 유효. 200건 단위라 대량 객체는 호출 수가 많음 |
| 삭제 반영 | Deleted Object Record ID (30일 보관) |
| 증분 | Object API는 불가 → 증분 단계에서는 VQL로 전환 검토 |
| 호출 제한 | 일반 API는 지연, 로그인은 실패. 응답 헤더로 남은 호출 수 확인 |

## 확인이 필요한 것

- [ ] 고객사 Vault의 비활성 세션 유지 시간
- [ ] 고객사 Vault의 버스트 한도 (API Usage Logs)
- [ ] 비활성 필드를 `fields=`에 넣었을 때 동작 (값/빈 값/오류)
- [ ] 필드가 많은 객체에서 `fields=` URL 길이 문제 여부
- [ ] `next_page`를 DataStage REST 노드에서 반복 처리하는 방법

- [객체메타_DDL생성.md](객체메타_DDL생성.md): 객체 메타 JSON 저장 후 DBeaver SQL로 RAW DDL 만들기
- [veeva_auth.sh](veeva_auth.sh), [metatable.sh](metatable.sh): 객체 메타 파이프라인용 Bash 노드 스크립트
- [VQL_적재_파이프라인.md](VQL_적재_파이프라인.md), [vql_info.sh](vql_info.sh): 메타의 VQL로 호출해 RAW까지 적재하는 순서
- [expand.sh](expand.sh): veeva_json 응답(SUCCESS만)을 RAW 객체 테이블로 펼쳐 넣는 Expand 노드
- [VQL_페이징.md](VQL_페이징.md): next_page로 100건 넘는 응답 이어 받기 (REST_Query 페이지 반복)
