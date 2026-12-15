# Veeva Vault 연동 API 정리 (EQUIS 원천)

Veeva Vault Developer Portal 의 연동 대상 API 5개를 정리한 문서입니다.
DataStage(또는 Python)로 Vault 데이터를 Iceberg landing zone 에 적재할 때 참고합니다.

> - 기준: Vault API 문서 v24.3 (`limited.veevavault.dev`). 고객사 Vault 버전에 맞춰 `{version}` 을 바꿔 쓰세요 (예: `v24.3`).
> - 이 프로젝트 조건: **Direct Data API 사용 불가** (고객사 승인 안 됨) → 아래 일반 API 로만 수집.
> - 숫자(기본 한도 등)는 Vault 별로 설정이 다를 수 있으니 실제 응답 헤더/관리자 화면으로 확인하세요.

---

## 한눈에 보기

| # | API | 메서드 · 경로 | 용도 | 조건(WHERE) | 한 번에 최대 |
|---|---|---|---|---|---|
| 1 | Retrieve Object Collection | `GET /api/{version}/metadata/vobjects` | Vault 에 있는 **객체(테이블) 목록** | ✕ | 전체 한 번에 |
| 2 | Retrieve Object Metadata | `GET /api/{version}/metadata/vobjects/{object_name}` | 한 객체의 **필드(컬럼) 정의** | ✕ | 1개 객체 |
| 3 | Retrieve Object Record Collection | `GET /api/{version}/vobjects/{object_name}` | 한 객체의 **레코드 전체** | **✕ (필터 없음)** | 200건/페이지 |
| 4 | Retrieve Object Record | `GET /api/{version}/vobjects/{object_name}/{id}` | **레코드 1건** 상세 | ✕ (ID 로만) | 1건 |
| 5 | Submit VQL Query (Retrieve Records) | `POST /api/{version}/query` | **조건 걸어서 레코드 조회** (SQL 비슷한 VQL) | **○** | 1,000건/페이지 (기본) |

참고(보조): 삭제된 레코드 ID 조회 `GET /api/{version}/objects/deletions/vobjects/{object_name}` — 증분 적재에서 삭제 반영용 ([아래](#부록-a-삭제된-레코드-id-조회)).

**정리하면**

- 메타데이터(테이블/컬럼 정의) → 1, 2
- 소량 마스터 전체 수집 → 3 (조건 불가, 200건씩)
- 대량·증분 수집 → **5 (VQL)** — 조건을 걸 수 있는 건 VQL 뿐
- 4 는 건별 확인용 (대량 수집에 쓰면 호출 수가 레코드 수만큼 필요)

---

## 0. 공통: 인증 · 호출 한도

### 인증

1. `POST https://{vaultDNS}/api/{version}/auth`
   - `Content-Type: application/x-www-form-urlencoded`
   - body: `username={id}&password={pw}`
2. 응답 JSON 의 `sessionId` 를 이후 모든 요청 헤더에 넣음
   - `Authorization: {sessionId}` (또는 `Authorization: Bearer {sessionId}`)
3. 최신 버전은 **API Access Token**(`veeva-vault-...` 로 시작) 을 `Authorization: Bearer {token}` 으로 쓰는 방식을 권장함. 사용 가능 여부는 고객사 Vault 관리자에게 확인.

| 항목 | 내용 |
|---|---|
| 세션 유지 | 마지막 요청 이후 **유휴 시간**이 지나면 만료 (시간은 Vault 관리자가 설정, Vault 마다 다름) |
| 최대 세션 | 계속 써도 **48시간**이면 만료 → 다시 인증 |
| 권장 | 배치 1회 실행 동안 sessionId 하나를 재사용. 요청마다 auth 를 부르지 말 것 |
| 인증 호출 한도 | `/auth` 호출은 별도 한도(1분 단위)로 계산됨. 너무 자주 부르면 실패 |
| 권한 | 계정에 API 권한(`VaultActions_API_Access`)이 없으면 인증은 되지만 다른 API 가 `INSUFFICIENT_ACCESS` 로 실패 |
| 응답 확인 | 인증 응답의 `vaultId` 가 의도한 Vault 인지 확인 (한 도메인에 Vault 가 여러 개면 기본 Vault 로 붙을 수 있음) |

### 호출 한도 (Burst Limit)

| 항목 | 내용 |
|---|---|
| 기준 | **5분 단위 창**에서 받을 수 있는 호출 수 (예: 기본값 예시 2,000건/5분) |
| 넘으면 | 에러가 아니라 **응답이 지연됨** (v21.1+ 는 남은 시간 동안 호출당 500ms 지연) |
| 일일 한도 | v21.1 부터 일일 한도는 적용 안 함 |
| 확인 헤더 | `X-VaultAPI-BurstLimit` (창당 최대), `X-VaultAPI-BurstLimitRemaining` (남은 호출), `X-VaultAPI-ResponseDelay` (지연 ms) |
| VQL 추가 제한 | 사용자당 **동시 쿼리 5개**(기본), 쿼리 **타임아웃 30분**(기본) |

**배치 구현 규칙**

- 매 응답마다 `X-VaultAPI-BurstLimitRemaining` 을 읽고, 일정 값 이하(예: 100)면 다음 5분 창까지 대기
- 병렬로 여러 개 돌려도 한도는 Vault 전체(사용자) 공용 → 큰 수집은 **순차** 실행
- 실패 시 재시도는 지수 백오프(1s → 2s → 4s …), 최대 횟수 제한
- 지원 문의용으로 `X-VaultAPI-ExecutionId` 를 로그에 남김

### 공통 헤더 / 응답 형태

| 헤더 | 값 |
|---|---|
| `Authorization` | `{sessionId}` |
| `Accept` | `application/json` (기본) 또는 `application/xml` |

```json
{ "responseStatus": "SUCCESS", "responseDetails": { ... }, "data": [ ... ] }
```

- `responseStatus` 가 `FAILURE` 면 `errors[].type` / `errors[].message` 확인 (HTTP 200 으로 와도 실패일 수 있음 → **반드시 responseStatus 로 성공 판단**)
- 객체/필드 이름은 API 이름(`name__v`) 기준: 표준 `__v`, 시스템 `__sys`, 커스텀 `__c`

---

## 1. Retrieve Object Collection — 객체 목록

```
GET /api/{version}/metadata/vobjects
```

| 구분 | 내용 |
|---|---|
| 기능 | Vault 의 **표준 + 커스텀 객체 전체 목록** (요약) |
| 파라미터 | `loc=true` → 라벨 번역 문자열(`localized_data`) 포함 (기본 false) |
| 응답 (`objects[]`) | `name`(API 이름, 예 `product__v`), `label`, `label_plural`, `prefix`, `url`, `source`(system/standard/custom), `status`(예 `active__v`), `configuration_state`, `in_menu`, `order` |
| 페이징 | 없음 (한 번에 전체) |

**용도**

- 수집 대상 객체 목록 만들기 / 통제 테이블(`ctl_ingest_target`) 초기 데이터
- `status` 가 비활성인 객체는 제외
- `configuration_state` 가 `IN_DEPLOYMENT` 면 객체 설정 변경이 진행 중 → 메타 재수집 필요할 수 있음

**제약**

- 필드 정보는 없음 → 2번 API 로 객체별 조회
- 응답에 모든 속성이 항상 있는 건 아님 (객체마다 일부 속성 생략 가능)

---

## 2. Retrieve Object Metadata — 필드(컬럼) 정의

```
GET /api/{version}/metadata/vobjects/{object_name}
```

| 구분 | 내용 |
|---|---|
| 기능 | 한 객체의 **객체 속성 + 필드 목록 + 관계** |
| 파라미터 | `loc=true` → 번역 라벨 포함 |
| 객체 속성 | `name`, `label`, `description`, `status`, `object_class`, `data_store`, `auditable`, `dynamic_security`, `available_lifecycles`, `relationships`, `fields` 등 |
| 필드 속성 (`fields[]`) | `name`, `label`, `type`, `required`, `editable`, `status`, `order`, `lookup_relationship_name`, `lookup_source_field`, `description` 등 |
| 관계 (`relationships[]`) | `relationship_name`, `field`, `relationship_type`, 대상 `object` |

**용도**

- **Iceberg DDL 생성용 메타데이터** (컬럼명 = 필드 `name`, 타입 = 필드 `type`)
- 결과를 엑셀로 만들어 `type_converting` 의 `DDL_VeevaVault.py` 입력으로 사용
- VQL `SELECT` 에 넣을 필드 목록 자동 생성

**제약 / 주의**

- 객체 메타 응답에는 길이·자릿수(`max_length`, 소수 자릿수 등)가 항상 오지 않음 →
  필드 단건 메타 `GET /api/{version}/metadata/vobjects/{object_name}/fields/{field_name}` 에서 `max_length`, `unique`, `format_mask`, `encrypted` 등 확인
- Object(참조) 필드 값은 **참조 레코드의 ID** 로 내려옴 → 이름이 필요하면 VQL 관계 조회 또는 별도 객체 수집 후 조인
- `status` 가 비활성인 필드는 수집 대상에서 뺄지 결정 필요

**필드 타입 → Iceberg(Presto) 참고** (`type_converting` 의 Veeva 규칙과 동일)

| Vault 필드 타입 | Iceberg (Presto) | 비고 |
|---|---|---|
| String / Text / Long Text / Rich Text | `varchar` | 길이 없음 |
| Picklist | `varchar` | 값 이름(`xxx__c`), 다중 선택은 콤마 구분 문자열 |
| Object / Parent Reference / Lookup | `varchar` | 참조 레코드 ID |
| ID / Component / Link | `varchar` | |
| Number | `decimal(p,s)` 또는 정수 | 소수 자릿수에 따라 |
| Currency / Percent | `decimal` | |
| Boolean / Yes/No | `boolean` | |
| Date | `date` | |
| DateTime | `timestamp` (UTC) | Vault DateTime 은 UTC 기준 |
| Formula | 결과 타입 확인 필요 | 임시로 `varchar` |

---

## 3. Retrieve Object Record Collection — 레코드 전체 조회

```
GET /api/{version}/vobjects/{object_name}?fields=id,name__v,modified_date__v&limit=200&offset=0&sort=id asc
```

| 파라미터 | 설명 |
|---|---|
| `fields` | 가져올 필드 (콤마 구분). **생략하면 `id`, `name__v` 만** 옴 → 반드시 지정 |
| `limit` | 페이지당 건수. **최대 200** (200 넘게 줘도 200) |
| `offset` | 건너뛸 건수 (2페이지 = `offset=200`) |
| `sort` | 정렬 필드 + `asc`/`desc` (예 `sort=name__v desc`) |

| 응답 (`responseDetails`) | 설명 |
|---|---|
| `total` | 전체 건수 |
| `offset`, `limit` | 이번 페이지 값 |
| `next_page`, `previous_page` | 다음/이전 페이지 URL (건수가 페이지보다 많을 때) |
| `object` | 객체 요약 (`configuration_state` 포함) |
| `data[]` | 레코드 |

**제약 (중요)**

- **WHERE 조건을 넣을 수 없음.** 문서상 파라미터는 `fields`, `limit`, `offset`, `sort` 뿐 → 항상 **전체 레코드** 대상
  - 증분(`modified_date__v > ...`) 불가 → 증분이 필요하면 **5번 VQL**
- 페이지당 **최대 200건** → 1만 건 = 50회, 100만 건 = 5,000회 호출
- `next_page`/`previous_page` URL 은 **약 15분**만 유효 → 오래 걸리는 수집은 끊길 수 있음 (`offset` 으로 다시 이어받기)
- 수집 중 데이터가 바뀌면 offset 이 밀려 **누락/중복** 가능 → `sort=id asc` 고정 + 적재 후 `id` 중복 제거
- `user__sys` 같은 시스템 객체는 Vault 가 만든 시스템 사용자 레코드도 함께 나옴

**용도**: 건수가 적은 **마스터/코드성 객체 전체 수집** (수천~수만 건)

---

## 4. Retrieve Object Record — 레코드 1건

```
GET /api/{version}/vobjects/{object_name}/{object_record_id}
```

| 구분 | 내용 |
|---|---|
| 기능 | ID 로 **레코드 1건의 모든 필드 값** 조회 |
| 파라미터 | 없음 (경로의 객체명 + 레코드 ID) |
| 응답 `data` | 레코드에 설정된 모든 필드와 값 (`id`, `name__v`, `created_date__v`, `modified_date__v`, `status__v`, 커스텀 필드 …) |
| 추가 | 객체에 Custom Sharing Rules 가 켜져 있으면 `manually_assigned_sharing_roles`(owner/viewer/editor 의 users·groups) 포함 |

**제약 / 용도**

- **조건 조회 불가, 1건씩만** → 대량 수집에 쓰면 레코드 수만큼 호출 (천만 건 = 천만 회) → 사용 금지
- `fields` 지정 없이 **전체 필드**가 오므로, 3/5번에서 어떤 필드가 있는지 확인하거나 **건별 검증/재처리**에 사용
- 단위테스트: 적재된 Iceberg 레코드 몇 건을 골라 이 API 결과와 값 비교

---

## 5. Submit VQL Query (Retrieve Records) — 조건 조회

```
POST /api/{version}/query
Content-Type: application/x-www-form-urlencoded

q=SELECT id, name__v, status__v, modified_date__v
  FROM product__v
  WHERE modified_date__v >= '2026-12-01T00:00:00.000Z'
  ORDER BY id ASC
```

| 헤더 | 설명 |
|---|---|
| `Content-Type` | `application/x-www-form-urlencoded` 또는 `multipart/form-data` |
| `X-VaultAPI-DescribeQuery: true` | 응답에 필드 메타데이터 포함 (선택) |
| `X-VaultAPI-RecordProperties` | `all` / `hidden` / `redacted` / `weblink` (선택) |

| body | 설명 |
|---|---|
| `q` | VQL 문장. **최대 50,000자**. 길어질 수 있으니 URL 이 아니라 **body** 로 보냄 |

| 응답 (`responseDetails`) | 설명 |
|---|---|
| `pagesize` | 페이지 크기 (객체 기본 1,000, 문서(documents)는 200) |
| `pageoffset` | 현재 페이지 시작 위치 |
| `size` | 이번 페이지 건수 |
| `total` | 전체 건수 |
| `next_page`, `previous_page` | 페이지 URL (항상 있는 건 아님) |

**페이징**

1. 첫 쿼리 → `data` 적재
2. `next_page` 가 있으면 그 URL 을 **POST** 로 호출 (세션 헤더 그대로) → 없을 때까지 반복
3. `next_page`/`previous_page` 는 마지막 호출 기준 **72시간** 유효 (점검·릴리스로 더 일찍 끊길 수 있어 보장 안 됨) → 끊기면 해당 구간 쿼리부터 다시
4. `PAGEOFFSET` 으로 직접 넘기는 것보다 `next_page` 사용 권장 (큰 데이터에서 `PAGEOFFSET` 은 느림)
5. `next_page` 호출도 burst 한도에 포함

**제약 / 주의**

- **조건을 걸 수 있는 유일한 API** (WHERE, ORDER BY, 관계 조회 등) — 단, SQL 이 아니라 VQL 이라 JOIN/GROUP BY 등 지원 범위가 다름. 문법은 VQL 문서 확인
- `SELECT *` 같은 전체 필드 선택이 없으므로 2번 메타로 필드 목록을 만들어 넣음
- 필드가 많아 응답이 크면 Vault 가 **페이지 크기를 1,000 보다 줄임** → 필요한 필드만 선택
- 일부 대상(legacy workflow, events, users)은 `next_page` 없이 한 페이지로 다 옴 → `PAGEOFFSET` 으로 나눠 조회
- **삭제된 레코드는 결과에 안 나옴** → 부록 A API 로 따로 수집
- 큰 데이터를 VQL 로 받으면 호출 수가 한도를 넘기 쉬움 (Veeva 는 대용량에 Direct Data API 나 Scheduled Data Exports 를 권장 — 이 프로젝트는 Direct Data 불가)

**권장 쿼리 패턴**

```sql
-- 초기 적재: 기간 구간으로 쪼개서 (구간별 재처리 가능)
SELECT {필드 목록} FROM {object}
WHERE created_date__v >= '{구간 시작}' AND created_date__v < '{구간 끝}'
ORDER BY id ASC

-- 증분 적재: 마지막 적재 시각 - 여유분(예: 1시간) 이후 변경분
SELECT {필드 목록} FROM {object}
WHERE modified_date__v >= '{last_success_ts - 1h}'
ORDER BY modified_date__v ASC, id ASC
```

- 날짜/시간 리터럴은 UTC ISO 형식 (`'2026-12-01T00:00:00.000Z'`)
- 증분은 `id` 기준 **MERGE** (여유분 때문에 같은 레코드가 다시 와도 안전)

---

## 부록 A. 삭제된 레코드 ID 조회

```
GET /api/{version}/objects/deletions/vobjects/{object_name}?start_date=2026-12-14T00:00:00Z&end_date=2026-12-15T00:00:00Z&limit=1000&offset=0
```

| 항목 | 내용 |
|---|---|
| 파라미터 | `start_date`, `end_date` (UTC, `YYYY-MM-DDTHH:MM:SSZ`, **최근 30일 이내**만), `limit` (0~5,000, 기본 1,000), `offset` |
| 응답 `data[]` | `id`, `date_deleted` |
| 보관 | 삭제 후 **30일**까지만 조회 가능 → 증분 배치가 30일 넘게 멈추면 삭제분 누락 |
| 형식 | `Accept: text/csv` 도 가능 |

증분 배치에서 VQL 변경분 MERGE 후, 이 API 로 받은 `id` 를 Iceberg 에서 삭제(또는 `del_yn = 'Y'` 표시).

---

## 부록 B. 수집 방식 선택 (Direct Data API 불가 기준)

| 객체 규모 | 초기 적재 | 증분 |
|---|---|---|
| 소량 (수만 건 이하) | 3번 Record Collection 전체, 또는 VQL 전체 | 매번 전체 재적재(덮어쓰기) 가능 |
| 중·대량 (수십만 건~) | VQL **기간 구간 분할** (월/주 단위), 야간에 며칠 나눠 실행 | VQL `modified_date__v` 증분 + 부록 A 삭제 반영 |
| 초대량 (천만 건~) | VQL 구간 분할 + 필요한 필드만 + burst 대기 로직. 가능하면 고객사에 Scheduled Data Exports(관리자 기능) 로 초기분 파일 제공 요청 | 위와 동일 |

**호출 수 계산 예** (VQL 1,000건/페이지 기준)

| 건수 | 호출 수 | 2,000건/5분 한도 기준 |
|---|---|---|
| 10만 | 100 | 한도 안 — 응답 시간만큼 걸림 |
| 100만 | 1,000 | 한도 안 — 응답 시간만큼 걸림 |
| 1,000만 | 10,000 | 5분 창 5개 이상 필요 (한도만으로 최소 25분, 응답 시간 포함하면 더 김) |

※ 한도는 Vault 의 다른 연동과 **공유**하므로 다른 시스템 연동이 많은 시간대는 피하기.

---

## 부록 C. DataStage 연동 메모

- **방법 1 (권장)**: 오케스트레이션 파이프라인의 **Run Bash script** 노드에서 Python 스크립트로 수집 → JSON/CSV 를 Object Storage 에 저장 → DataStage 플로우가 읽어 Iceberg 적재
  - 참고 코드: `datastage_json` repo 의 `scripts/dsops.py` (Vault 인증, VQL `next_page` 페이징, 재시도)
- **방법 2**: DataStage REST 커넥터로 직접 호출 — 페이징(`next_page` 반복)과 burst 대기 처리가 어려워 대량 수집에는 비추천
- 계정 정보(ID/PW/토큰)는 파라미터 셋 / 보안 저장소에 두고 코드·JSON 에 넣지 않기
- 통제 테이블 컬럼 예: `object_name`, `load_type`(FULL/INCR), `select_fields`, `last_success_ts`, `last_run_status`, `chunk_start`, `chunk_end`

---

## 참고 문서

- Retrieve Object Collection: https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-objects/retrieve-object-collection
- Retrieve Object Metadata: https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-objects/retrieve-object-metadata
- Retrieve Object Field Metadata: https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-objects/retrieve-object-field-metadata
- Retrieve Object Record Collection: https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-objects/retrieve-object-record-collection
- Retrieve Object Record: https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-objects/retrieve-object-record
- Submitting a Query (VQL): https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-query-language-vql/submitting-a-query
- Retrieve Deleted Object Record ID: https://limited.veevavault.dev/vault-api/api-reference/24.3/vault-objects/retrieve-deleted-object-record-id
- VQL 페이징: https://limited.veevavault.dev/vql/references/pagination-best-practices
- VQL 한도: https://general.veevavault.dev/vql/references/system-limits-performance/transaction-limits
- API 호출 한도: https://general.veevavault.dev/vault-api/references/api-rate-limits/
- 응답 헤더: https://limited.veevavault.dev/vault-api/references/response-headers/
- 세션 관리: https://limited.veevavault.dev/vault-api/explanation/session-management
- 인증: https://general.veevavault.dev/vault-api/getting-started/authenticating/
