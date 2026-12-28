# Veeva Vault 연동 API 정리

Veeva Vault 에서 데이터를 수집할 때 쓰는 API 를 **v23.3** 문서 기준으로 정리했습니다.

- 경로의 호스트는 `https://{Vault주소}` 이고, 버전은 모두 `v23.3` 입니다.
- Direct Data API 는 쓰지 않는 조건입니다. 아래의 일반 API 로만 수집합니다.
- 한도는 Vault 마다 다릅니다. 실제 값은 응답 헤더로 확인합니다.

실제로 만든 DataStage Flow 와 파이프라인은 [datastage_test](datastage_test) 에 있습니다.

## 목차

1. [한눈에 보기](#1-한눈에-보기)
2. [연결 방법](#2-연결-방법): DataStage REST 노드, Bash script
3. [공통 규칙](#3-공통-규칙): 응답 판단, 세션, 호출 한도
4. [인증 API](#4-인증-api)
5. [메타데이터 API](#5-메타데이터-api): 객체 목록, 객체의 필드
6. [데이터 API](#6-데이터-api): 레코드 조회, VQL, 삭제된 레코드
7. [수집 방식 고르기](#7-수집-방식-고르기)
8. [확인이 필요한 것](#8-확인이-필요한-것)
9. [참고 문서](#9-참고-문서)

---

## 1. 한눈에 보기

| 구분 | API | 메서드 · 경로 | 용도 |
|---|---|---|---|
| 인증 | User Name and Password | `POST /api/v23.3/auth` | 로그인 → `sessionId` |
| 인증 | Session Keep Alive | `POST /api/v23.3/keep-alive` | 세션 연장 |
| 인증 | Validate Session User | `GET /api/v23.3/objects/users/me` | 누구의 세션인지 확인 (연장 안 됨) |
| 인증 | Retrieve API Versions | `GET /api/` | 지원하는 API 버전 목록 |
| 메타 | Retrieve Object Collection | `GET /api/v23.3/metadata/vobjects` | **객체 목록** |
| 메타 | Retrieve Object Metadata | `GET /api/v23.3/metadata/vobjects/{객체}` | 객체 하나의 **필드 전체** |
| 메타 | Retrieve Object Field Metadata | `GET /api/v23.3/metadata/vobjects/{객체}/fields/{필드}` | 필드 하나의 상세 (길이 등) |
| 데이터 | Submit VQL Query | `POST /api/v23.3/query` | **조건을 걸어 레코드 조회** |
| 데이터 | Retrieve Object Record Collection | `GET /api/v23.3/vobjects/{객체}` | 레코드 여러 건 (조건 불가) |
| 데이터 | Retrieve Object Record | `GET /api/v23.3/vobjects/{객체}/{id}` | 레코드 1건 |
| 데이터 | Retrieve Deleted Object Record ID | `GET /api/v23.3/objects/deletions/vobjects/{객체}` | 최근 30일에 삭제된 레코드 ID |

DB 로 비유하면 이렇습니다.

| Vault | DB |
|---|---|
| 객체 (`product__v`) | 테이블 |
| 필드 (`name__v`) | 컬럼 |
| 레코드 | 행 |
| VQL | SELECT 문 (JOIN, `SELECT *` 는 없음) |

이름 끝의 `__v` 는 표준, `__sys` 는 시스템, `__c` 는 고객이 직접 만든 것입니다.

**수집 순서**: 로그인 → 객체 목록 → 객체마다 필드 조회 → 필드 이름으로 VQL 작성 → VQL 호출 → 다음 페이지가 없을 때까지 반복

---

## 2. 연결 방법

먼저 Bash script 로 연결과 인증이 되는지 확인하고, 되면 REST 노드를 만듭니다. Bash 노드는 DataStage 와 같은 클러스터에서 실행되므로, 여기서 연결이 안 되면 REST 노드에서도 안 됩니다.

공통으로 지킬 것:

- 주소는 IP 가 아니라 **호스트 이름**(`xxx.veevavault.com`)을 씁니다. IP 로 부르면 인증서 이름이 맞지 않습니다.
- 비밀번호는 **암호화(Encrypted) 파라미터**로 넘깁니다. 스크립트나 Flow 기본값에 적지 않습니다.
- `sessionId` 도 비밀번호처럼 다룹니다. 로그인 응답은 테이블에 저장하지 않습니다.

### 2-1. DataStage REST 노드에서 연결

로그인을 어디서 하는지에 따라 두 가지입니다.

| 방식 | 흐름 | 쓸 때 |
|---|---|---|
| A. Flow 안에서 로그인 | `REST_Auth → REST_조회 → 저장 노드` | 한 번만 호출하는 시험 |
| B. Pipeline 에서 로그인 | `Veeva_Auth (Bash) → Loop { Run DataStage job }` | 객체를 여러 개 돌릴 때 |

객체마다 로그인하면 로그인 한도(1분 단위)에 걸려 **실패**합니다. Loop 를 돌 때는 꼭 B 로 합니다.

**A. REST_Auth 노드**

| 위치 | 항목 | 값 |
|---|---|---|
| Request | Method | POST |
| Request | URL | `https://{Vault주소}/api/v23.3/auth` |
| Request | Header | `Content-Type: application/x-www-form-urlencoded`, `Accept: application/json` |
| Request | Body | raw, `application/x-www-form-urlencoded`. 내용은 `username=#p_user#&password=#p_pw#` |
| Response | Body | Text, `application/json` |
| Output 컬럼 | `sid` VarChar(1024) | `RESPONSE_BODY.sessionId` (Nullable 예) |
| Output 컬럼 | `auth_status` VarChar(50) | `RESPONSE_BODY.responseStatus` (Nullable 예) |

- 본문 값에 **따옴표를 넣지 않습니다.** 따옴표까지 아이디와 비밀번호로 전송됩니다.
- 비밀번호의 특수문자는 직접 바꿔 넣습니다: `%` → `%25`, `&` → `%26`, `+` → `%2B`, `=` → `%3D`, 공백 → `%20`. `%` 를 가장 먼저 바꿉니다.
- `sid` 길이는 1024 로 둡니다. sessionId 길이는 고정이 아니고, 문서가 1024자까지 잡으라고 권합니다.

**A. 다음 REST 노드**

| 항목 | 값 |
|---|---|
| Custom header `Authorization` | Derivation 에 입력 링크의 `sid` 컬럼 (`<링크명>.sid`) |
| Custom header `Accept` | `application/json` |

**B. sessionId 를 파라미터로 받기**

Flow 파라미터 `p_sid` (String)를 만들고, 맨 앞에 로그인 대신 세션을 연장하는 노드를 둡니다.

| 노드 | 항목 | 값 |
|---|---|---|
| REST_KeepAlive | Method / URL | POST, `https://{Vault주소}/api/v23.3/keep-alive` |
| REST_KeepAlive | Header | `Authorization` = `#p_sid#`, `Accept` = `application/json` |
| REST_KeepAlive | Body | `application/x-www-form-urlencoded`, 내용 `keepalive=1`. 본문이 비면 REST 노드가 실행 오류를 냄 |
| REST_KeepAlive | Output 컬럼 | `sid` VarChar(1024) = `p_sid`, `ka_status` VarChar(50) = `RESPONSE_BODY.responseStatus` |
| 다음 REST 노드 | Header | `Authorization` = 입력 링크의 `sid` 컬럼 |

`p_sid` 의 기본값은 비워 둡니다. 세션이 끊겨도 **Job 은 성공으로 끝나고** 응답에 `FAILURE` 가 저장되므로, 저장한 응답의 `responseStatus` 를 확인합니다.

### 2-2. Bash script 에서 연결

Orchestration Pipeline 의 **Run Bash script** 노드 하나로 네트워크 연결과 로그인을 차례로 확인합니다.

스크립트: [veeva_auth.sh](<참고용 script/veeva_auth.sh>) 를 노드에 그대로 붙여 넣습니다. 노드에 `curl` 과 `jq` 가 있어야 합니다.

| 환경 변수 | 값 |
|---|---|
| `VEEVA_HOST` | Vault 주소. `https://` 와 `/` 없이 (예: `xxx.veevavault.com`) |
| `VEEVA_USER` | Veeva 로그인 아이디 |
| `VEEVA_PASSWORD` | 암호화 파라미터를 선택 |
| `VEEVA_API_VER` | 비우면 `v23.3` |

- 비밀번호의 특수문자는 스크립트가 알아서 바꾸므로 그대로 넣습니다.
- 다음 노드로 넘기려면 출력 변수 `session_id` (String)를 추가합니다. 시험만 할 때는 없어도 됩니다.
- 여러 객체를 적재하는 파이프라인에서는 [datastage_test 의 veeva_auth.sh](datastage_test/scripts/veeva_auth.sh) 를 씁니다. 네트워크 확인 없이 로그인만 하고 출력 변수가 `sid` 입니다.

**결과 보기**

| 로그 | 뜻 | 할 일 |
|---|---|---|
| `연결 실패` | 클러스터에서 외부로 못 나감 | 방화벽 허용(`*.veevavault.com:443`) 또는 프록시 정보를 관리자에게 요청 |
| `프록시 환경 변수` 에 값이 보임 | 프록시를 거치는 환경 | REST 노드에도 같은 프록시를 설정 |
| `연결 성공` 뒤에 `USERNAME_OR_PASSWORD_INCORRECT` | 연결은 됨. 아이디나 비밀번호가 틀림 | 값 확인 |
| `연결 성공` 뒤에 IP·접근 제한 오류 | Veeva 가 접속 IP 를 제한함 | Veeva 관리자에게 클러스터의 외부 IP 허용 요청 |
| `인증 성공` | 모두 정상 | 함께 나온 `vaultId` 가 원하는 Vault 인지 확인 |

---

## 3. 공통 규칙

### 헤더

| 헤더 | 값 |
|---|---|
| `Authorization` | `{sessionId}` 또는 `Bearer {sessionId}` (로그인 제외) |
| `Accept` | `application/json` (기본) 또는 `application/xml` |

### 성공인지 판단하기

Vault 는 요청을 처리하면 실패해도 **HTTP 200** 을 돌려줍니다. HTTP 코드가 아니라 응답의 `responseStatus` 로 판단합니다.

| `responseStatus` | 뜻 |
|---|---|
| `SUCCESS` | 성공 |
| `WARNING` | 처리는 됐고 경고가 있음. `warnings` 를 확인 |
| `FAILURE` | 요청이 잘못됨. `errors` 를 확인 |
| `EXCEPTION` | Vault 쪽 시스템 오류. `errors` 를 확인 |

- `errors` 의 `type` 은 정해진 값이지만 `message` 는 바뀔 수 있습니다. 프로그램에서는 `type` 으로만 비교합니다.
- HTTP 200 이 아니면 Vault 가 아니라 네트워크 문제일 가능성이 큽니다.

| 자주 보는 `type` | 뜻 |
|---|---|
| `INVALID_SESSION_ID` | 세션이 만료됐거나 잘못됨 → 다시 로그인 |
| `USERNAME_OR_PASSWORD_INCORRECT` | 아이디나 비밀번호가 틀림 |
| `INSUFFICIENT_ACCESS` | 계정에 권한이 없음 |
| `INCORRECT_QUERY_SYNTAX_ERROR` | VQL 문법 오류 |

### 세션

| 항목 | 내용 |
|---|---|
| 활동이 없을 때 | Vault 관리자가 정한 시간이 지나면 만료 |
| 최대 시간 | **48시간.** 계속 써도 늘어나지 않고 바꿀 수도 없음 |
| 강제 만료 | 비밀번호를 바꾸거나 계정이 비활성화되면 끊김 |
| 권장 | 로그인 한 번으로 받은 `sessionId` 를 배치가 끝날 때까지 다시 씀 |

### 호출 한도

| 한도 | 단위 | 넘으면 |
|---|---|---|
| 일반 API | 5분 | 남은 시간 동안 응답이 **늦어짐** |
| 로그인 (`/auth`) | 1분, 아이디와 Vault 주소별 | 절반을 넘으면 늦어지고, 다 쓰면 **실패** |
| VQL 동시 실행 | 사용자당 5개 | 앞의 쿼리가 끝날 때까지 늦어짐 |
| VQL 실행 시간 | 기본 30분 | 실패. **같은 쿼리는 기본 24시간 동안 다시 실행할 수 없음** (v23.1 부터) |
| 하루 한도 | 없음 | v21.1 부터 적용하지 않음 |

한도 숫자는 응답 헤더에서 봅니다.

| 헤더 | 뜻 |
|---|---|
| `X-VaultAPI-BurstLimit` | 5분 동안 부를 수 있는 횟수 (로그인 응답에서는 1분) |
| `X-VaultAPI-BurstLimitRemaining` | 남은 횟수 |
| `X-VaultAPI-ResponseDelay` | 늦어진 시간(ms). 늦어졌을 때만 나옴 |

- 한도는 다른 연동과 나눠 씁니다. 대량 수집은 객체를 하나씩 **차례로** 돌립니다.
- 시간이 초과되어 막힌 쿼리는 조건이나 기간을 바꿔 나눠서 실행합니다.

---

## 4. 인증 API

### 4-1. 로그인

`POST /api/v23.3/auth`

| 본문 | 필수 | 설명 |
|---|---|---|
| `username` | O | Vault 아이디 |
| `password` | O | 비밀번호 |
| `vaultDNS` | | 넣으면 주소의 Vault 대신 이 Vault 로 로그인 |

| 응답 | 설명 |
|---|---|
| `sessionId` | 이후 호출의 `Authorization` 헤더에 넣는 값 |
| `vaultId` | 이 세션이 연결된 Vault |
| `vaultIds` | 이 사용자가 쓸 수 있는 Vault 목록 (`id`, `name`, `url`) |
| `userId` | 사용자 번호 |

**`vaultId` 를 꼭 확인합니다.** 주소의 Vault 에 로그인할 수 없으면 실패하지 않고 **다른 Vault 의 세션**을 줄 수 있습니다. 마지막으로 로그인한 Vault, 그다음은 가장 오래된 활성 Vault 순서입니다.

로그인에 쓴 버전과 그 뒤에 부르는 API 의 버전은 달라도 됩니다.

### 4-2. 세션 연장 (Keep Alive)

`POST /api/v23.3/keep-alive`

- 성공하면 `{"responseStatus": "SUCCESS"}` 만 옵니다.
- 세션이 살아 있는지 확인하면서 연장까지 됩니다. 48시간을 넘길 수는 없습니다.

### 4-3. 세션 사용자 확인

`GET /api/v23.3/objects/users/me`

- 누구의 세션인지 확인할 때만 씁니다. **세션을 연장하지 않습니다.**
- 세션이 잘못됐으면 `INVALID_SESSION_ID` 오류가 옵니다.

### 4-4. API 버전 목록

`GET /api/` 는 이 Vault 가 지원하는 API 버전과 주소를 돌려줍니다. `v23.3` 이 있는지 확인할 때 씁니다.

v23.3 의 인증 API 목록에는 세션을 끝내는 API(End Session)와 API Access Token 이 없습니다. 세션은 시간이 지나면 끝납니다.

---

## 5. 메타데이터 API

### 5-1. 객체 목록

`GET /api/v23.3/metadata/vobjects`

표준 객체와 고객이 만든 객체 전체를 한 번에 돌려줍니다. 페이지는 없고, 필드 정보는 들어 있지 않습니다.

| 응답 `objects[]` | 설명 | 쓰는 곳 |
|---|---|---|
| `name` | API 이름 (`product__v`) | 수집 대상 이름 |
| `label` | 화면에 보이는 이름 | |
| `source` | `system`, `standard`, `custom` | |
| `status` | 상태 (`active__v`) | 활성 객체만 고르기 |
| `configuration_state` | `STEADY_STATE` 또는 `IN_DEPLOYMENT` | `IN_DEPLOYMENT` 면 설정을 바꾸는 중 |

파라미터 `loc=true` 를 넣으면 번역된 이름이 함께 옵니다.

→ 실제 조회와 저장: [01_객체목록_조회.md](datastage_test/01_객체목록_조회.md)

### 5-2. 객체의 필드 전체

`GET /api/v23.3/metadata/vobjects/{객체}`

객체 하나의 설정과 필드 전체를 돌려줍니다. 필드를 하나씩 부르지 않고 이 API 한 번으로 받습니다.

| 응답 `object.fields[]` | 설명 | 쓰는 곳 |
|---|---|---|
| `name` | 필드 이름 (`name__v`) | VQL 의 SELECT 목록, Iceberg 컬럼 이름 |
| `type` | 필드 타입 (`ID`, `String` 등) | 타입 결정, 긴 텍스트 구분 |
| `status` | 상태 **배열** (`["active__v"]`) | `active__v` 가 있는 필드만 사용 |
| `required` | 필수 입력 여부 | `false` 면 빈 값이 있을 수 있음 |
| `lookup_relationship_name`, `lookup_source_field` | 다른 객체에서 가져온 필드의 정보 | 참조 구분 |

`object.relationships[]` 에는 다른 객체와의 관계(`relationship_name`, `field`, `relationship_type`, 대상 `object`)가 있습니다.

- 비활성 필드가 응답에서 빠지는지는 문서에 없습니다. `status` 로 걸러야 안전합니다.
- 응답 예시에 필드 길이(`max_length`)가 없습니다. 필요하면 5-3 을 씁니다.

→ 실제 조회와 DDL 만들기: [02_객체메타_DDL생성.md](datastage_test/02_객체메타_DDL생성.md)

### 5-3. 필드 하나

`GET /api/v23.3/metadata/vobjects/{객체}/fields/{필드}`

5-2 의 항목에 `max_length`, `unique`, `encrypted`, `value_format` 등이 더 나옵니다. 필드 수만큼 부르면 호출 한도를 쓰므로 특정 필드를 확인할 때만 씁니다.

### 5-4. 필드 타입과 Iceberg 타입

RAW 에는 모두 `varchar` 로 받고 있습니다. 아래는 그다음 단계에서 타입을 정할 때 참고합니다.

| 필드 타입 | VQL 로 받은 값 | Iceberg 타입 |
|---|---|---|
| `ID`, `String` | 문자열 | `varchar` |
| **`LongText`** | **기본은 앞 250자만** ([6-2](#긴-텍스트-필드는-250자에서-잘립니다)) | `varchar` |
| **`RichText`** | **기본은 앞 250자만**, 서식 없이 | `varchar` |
| `Number` | 필드에 설정된 소수 자릿수대로 | `decimal(p,s)` 또는 정수 |
| 통화 (Currency) | 문자열. 소수점 아래가 항상 붙음 (`10.00`) | `decimal(p,s)` |
| `Boolean` | true / false | `boolean` |
| `Date` | `2026-01-16` | `date` |
| `DateTime` | `2026-01-15T07:30:00.000Z` (**UTC**) | `timestamp` |
| `Picklist` | 배열 (`["a__c"]`) | `varchar` |
| `Object`, `ObjectReference`, `ObjectParent` | 참조하는 레코드의 ID | `varchar` |
| Lookup | 참조하는 객체의 값 (읽기 전용) | 원래 필드의 타입 |
| Formula | 조회할 때 계산한 값. 계산에 실패하면 `null` | 결과를 보고 결정 |

타입 이름은 버전 표시가 없는 Vault 문서를 기준으로 적었습니다. 실제 이름은 5-2 의 응답에서 확인합니다.

---

## 6. 데이터 API

### 6-1. 어떤 것을 쓸지

| 항목 | VQL (6-2) | Record Collection (6-3) |
|---|---|---|
| 조건, 증분 | **가능** | 불가. 매번 전체 |
| 한 페이지 | 기본 1,000건 | 최대 200건 |
| 다음 페이지 주소 유효 시간 | 72시간 | 약 15분 |
| 필드 목록 | 본문 (최대 50,000자) | URL (길어지면 문제가 될 수 있음) |
| 10만 건 호출 수 | 약 100번 | 약 500번 |

수집에는 VQL 을 씁니다.

### 6-2. VQL 로 조회

`POST /api/v23.3/query`

| 구분 | 이름 | 값 |
|---|---|---|
| 헤더 | `Content-Type` | `application/x-www-form-urlencoded` 또는 `multipart/form-data` |
| 헤더 (선택) | `X-VaultAPI-DescribeQuery` | `true` 면 필드 정보(`type`, `max_length`, `scale` 등)가 함께 옴 |
| 본문 | `q` | VQL. **최대 50,000자**. URL 이 아니라 본문으로 보냄 |

```sql
SELECT id, name__v, status__v, modified_date__v
FROM product__v
WHERE modified_date__v >= '2026-12-01T00:00:00.000Z'
ORDER BY id ASC
PAGESIZE 1000
```

| 응답 `responseDetails` | 설명 |
|---|---|
| `total` | 전체 건수 |
| `size` | 이번 페이지의 건수 |
| `pagesize`, `pageoffset` | 페이지 크기, 시작 위치 |
| `next_page`, `previous_page` | 다음, 이전 페이지 주소. 없을 수도 있음 |

레코드는 `data[]` 에 있습니다.

**문법에서 주의할 것**

- `SELECT *` 가 없습니다. 5-2 로 받은 필드 이름을 모두 적습니다.
- 날짜는 **UTC** 이고 작은따옴표로 감쌉니다. 날짜는 `'2026-01-16'`, 날짜·시각은 `'2026-01-15T07:30:00.000Z'` 입니다. 한국 시각에서 9시간을 뺍니다.
- `TODAY`, `DAYS_AGO:1` 같은 날짜 표현은 v24.3 부터라 **v23.3 에서는 쓸 수 없습니다.**
- Formula 필드는 `WHERE`, `ORDER BY` 에 쓸 수 없습니다.
- 삭제된 레코드는 나오지 않습니다. 6-5 로 따로 조회합니다.

#### 긴 텍스트 필드는 250자에서 잘립니다

`LongText`, `RichText` 필드를 이름만 적어 조회하면 **앞 250자만** 옵니다. 오류나 경고가 없어서 잘린 줄 모르고 지나가기 쉽습니다. 전체 값은 함수로 받습니다.

| 필드 타입 | 쓰는 법 | 결과 |
|---|---|---|
| `LongText` | `LONGTEXT(필드)` | 전체 값 |
| `RichText` | `RICHTEXT(필드)` | 서식(HTML)을 포함한 전체 값 |
| `RichText` | `LONGTEXT(필드)` | 서식을 뺀 전체 값 |

```sql
SELECT id, LONGTEXT(comments__c) AS comments_full
FROM product__v
```

- 이 함수에는 `AS` 로 별칭을 붙일 수 있고, 응답의 이름도 별칭으로 바뀝니다.
- 별칭 없이 썼을 때 응답에 어떤 이름으로 오는지는 문서에 없습니다. 객체 하나로 먼저 확인합니다.
- 해당 필드를 찾고 이미 적재한 값이 잘렸는지 확인하는 SQL 은 [03_VQL_적재_파이프라인.md](datastage_test/03_VQL_적재_파이프라인.md#6-긴-텍스트가-잘렸는지-확인) 의 6번에 있습니다.

#### 페이지 넘기기

1. 첫 응답의 `next_page` 를 봅니다.
2. 값이 있으면 그 주소를 **POST** 로 호출합니다. 헤더는 같습니다.
3. `next_page` 가 없을 때까지 반복합니다.

| 항목 | 내용 |
|---|---|
| 기본 페이지 크기 | 객체 1,000건, 문서(`documents`) 200건, 하위 쿼리 250건 |
| 크기 조절 | VQL 끝에 `PAGESIZE 1000`. 최댓값은 문서에 없음 |
| 크기가 줄어드는 경우 | 필드가 많거나 긴 텍스트가 있으면 Vault 가 스스로 줄임. 그래서 건수가 아니라 `next_page` 로 끝을 판단 |
| 주소 유효 시간 | 처음 조회 또는 마지막 페이지 호출부터 72시간. 점검이 있으면 더 일찍 끊길 수 있음 |
| `next_page` 가 없는 대상 | 레거시 workflow, events, users. 한 페이지로 모두 오므로 나눠 받을 때는 `PAGEOFFSET` 사용 |

`PAGEOFFSET` 으로 직접 넘기는 것보다 `next_page` 를 권장합니다.

→ 실제 적재: [03_VQL_적재_파이프라인.md](datastage_test/03_VQL_적재_파이프라인.md), 페이지 반복 설정: [04_VQL_페이징.md](datastage_test/04_VQL_페이징.md)

### 6-3. 레코드 여러 건 (Record Collection)

`GET /api/v23.3/vobjects/{객체}?fields=id,name__v&limit=200`

| 파라미터 | 설명 |
|---|---|
| `fields` | 가져올 필드 (쉼표로 구분). **없으면 `id`, `name__v` 만 옴** |
| `limit` | 한 페이지 건수. 기본값과 최댓값 모두 200. 더 크게 넣으면 무시됨 |
| `offset` | 시작 위치. 문서 기준으로 `offset=201` 이 두 번째 페이지 |
| `sort` | 정렬 (`name__v desc`) |

- 조건을 걸 수 없어 매번 전체를 받습니다.
- `next_page` 주소는 약 15분만 유효합니다.

건수가 적은 객체를 간단히 확인할 때 씁니다.

### 6-4. 레코드 1건

`GET /api/v23.3/vobjects/{객체}/{id}`

- 필드를 지정하지 않아도 그 레코드의 필드가 모두 옵니다.
- 적재한 값이 맞는지 몇 건만 골라 비교할 때 씁니다. 수집용으로 쓰면 레코드 수만큼 호출해야 합니다.

### 6-5. 삭제된 레코드

`GET /api/v23.3/objects/deletions/vobjects/{객체}`

| 파라미터 | 설명 |
|---|---|
| `start_date`, `end_date` | 조회 기간. UTC, `2026-12-14T00:00:00Z` 모양. 30일 이내만 가능 |
| `limit` | 0 ~ 5,000, 기본 1,000 |
| `offset` | 건너뛸 건수, 기본 0 |

- 응답 `data[]` 에 `id`, `date_deleted` 가 옵니다.
- **삭제하고 30일이 지나면 조회할 수 없습니다.** 증분 적재를 한다면 30일 안에 한 번은 꼭 돌려야 삭제를 놓치지 않습니다.
- 다른 조회 API 와 달리 `offset=50` 은 50건을 건너뛴다는 뜻입니다.

---

## 7. 수집 방식 고르기

| 객체 크기 | 처음 적재 | 그다음 |
|---|---|---|
| 수만 건 이하 | VQL 로 전체 | 매번 전체를 다시 받아도 됨 |
| 수십만 건 이상 | VQL 을 기간으로 나눠서 | `modified_date__v` 로 증분 + 삭제 반영(6-5) |
| 천만 건 이상 | 필요한 필드만, 기간으로 나눠 며칠에 걸쳐 | 위와 같음 |

```sql
-- 처음 적재: 기간으로 나눔 (실패하면 그 기간만 다시)
SELECT 필드목록 FROM 객체
WHERE created_date__v >= '시작' AND created_date__v < '끝'
ORDER BY id ASC

-- 증분: 마지막 적재 시각보다 조금 앞(예: 1시간)부터
SELECT 필드목록 FROM 객체
WHERE modified_date__v >= '마지막 적재 시각 - 1시간'
ORDER BY modified_date__v ASC, id ASC
```

증분은 앞뒤가 겹치게 받으므로, 저장할 때 `id` 기준으로 합쳐 중복을 없앱니다.

**호출 수** (한 페이지 1,000건 기준)

| 건수 | 호출 수 |
|---|---|
| 10만 | 100 |
| 100만 | 1,000 |
| 1,000만 | 10,000 |

5분에 2,000번이 한도라면 1,000만 건은 5분 구간이 5개 필요하고, 한 구간에 더 부르면 그때부터 응답이 늦어집니다. 필드가 많으면 페이지가 작아져 호출 수가 더 늘어납니다.

---

## 8. 확인이 필요한 것

- [ ] 우리 Vault 의 세션 유지 시간 (활동이 없을 때)
- [ ] 우리 Vault 의 5분, 1분 호출 한도 (응답 헤더)
- [ ] `LongText`, `RichText` 필드가 있는 객체와 250자에서 잘린 값이 있는지
- [ ] `LONGTEXT(필드)` 를 별칭 없이 썼을 때 응답에 오는 이름
- [ ] 비활성 필드를 VQL 에 넣었을 때의 동작 (값, 빈 값, 오류)

---

## 9. 참고 문서

**v23.3 문서**

- [인증](https://general.veevavault.dev/vault-api/api-reference/23.3/authentication/) · [로그인](https://general.veevavault.dev/vault-api/api-reference/23.3/authentication/user-name-and-password) · [Keep Alive](https://general.veevavault.dev/vault-api/api-reference/23.3/authentication/session-keep-alive) · [세션 사용자 확인](https://general.veevavault.dev/vault-api/api-reference/23.3/authentication/validate-session-user)
- [객체 목록](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-objects/retrieve-object-collection) · [객체 메타](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-objects/retrieve-object-metadata) · [필드 메타](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-objects/retrieve-object-field-metadata)
- [VQL 호출](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-query-language-vql/submitting-a-query) · [Record Collection](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-objects/retrieve-object-record-collection) · [레코드 1건](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-objects/retrieve-object-record) · [삭제된 레코드](https://general.veevavault.dev/vault-api/api-reference/23.3/vault-objects/retrieve-deleted-object-record-id)
- [오류](https://general.veevavault.dev/vault-api/api-reference/23.3/errors)

**버전 구분이 없는 문서** (적용 버전이 적혀 있으면 v23.3 에 맞는 것만 옮김)

- [호출 한도](https://general.veevavault.dev/vault-api/references/api-rate-limits/) · [세션 관리](https://general.veevavault.dev/vault-api/explanation/session-management)
- [VQL 페이징](https://general.veevavault.dev/vql/references/pagination-best-practices) · [페이지 크기](https://general.veevavault.dev/vql/references/system-limits-performance/page-size-specifications) · [VQL 한도](https://general.veevavault.dev/vql/references/system-limits-performance/transaction-limits)
- [LONGTEXT()](https://general.veevavault.dev/vql/functions-options/longtext/) · [필드 타입별 조회](https://general.veevavault.dev/vql/references/system-limits-performance/queryable-field-types/) · [날짜 형식](https://general.veevavault.dev/vql/references/language-specifications/data-types-formats/)
