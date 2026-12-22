# Veeva Vault 연결 시험 (DataStage 파이프라인)

DataStage가 돌아가는 클러스터에서 Veeva Vault API까지 **연결이 되는지**, **인증이 되는지**를 확인하는 Bash 스크립트입니다.

API 목록과 호출 방법은 [`veeva_vault_api`](../veeva_vault_api)를 봅니다.

## 사용할 노드

**Orchestration Pipeline → Run Bash script** 노드 하나만 씁니다. ETL flow(DataStage flow)가 아닙니다.

- Bash 노드는 DataStage와 같은 클러스터 안에서 실행되므로, 여기서 연결이 안 되면 DataStage REST 노드에서도 안 됩니다.
- 이 환경의 Bash 노드에는 `curl`, `jq`가 있습니다 (`python3`는 없음).

## 1. 파이프라인 매개변수

| 이름 | 타입 | 값 |
|---|---|---|
| `veeva_password` | **암호화(Encrypted)** | Veeva 비밀번호 |

비밀번호는 스크립트나 환경 변수 값에 직접 쓰지 않습니다.

## 2. 노드 환경 변수

| 이름 | 값 |
|---|---|
| `VEEVA_HOST` | Vault 주소 (`https://`와 `/` 없이, 예: `xxx.veevavault.com`) |
| `VEEVA_API_VER` | API 버전 (예: `v23.3`). 비우면 `v23.3` |
| `VEEVA_USER` | Veeva 로그인 아이디 |
| `VEEVA_PASSWORD` | 파이프라인 매개변수 `veeva_password` 선택 |

IP가 아니라 **호스트 이름**을 씁니다. IP로 부르면 인증서 이름이 맞지 않고, Veeva가 어느 Vault인지 구분하지 못합니다.

## 3. 출력 변수 (선택)

다음 노드에서 sessionId를 쓰려면 출력 변수 `session_id` (String)를 추가합니다. 시험만 할 거면 만들지 않아도 됩니다.

sessionId는 비밀번호처럼 다뤄야 하는 값입니다. 실행 로그에 남을 수 있으니, 실제 수집에서는 인증과 데이터 조회를 같은 Bash 노드 안에서 처리하는 것을 권합니다.

## 4. 스크립트

[`veeva_auth.sh`](veeva_auth.sh) 내용을 노드의 스크립트 칸에 그대로 붙여넣습니다.

**빠른 시험용:** 매개변수·환경 변수 없이 값을 직접 넣는 [`veeva_auth_direct.sh`](veeva_auth_direct.sh)도 있습니다. 맨 위 4줄만 고쳐 붙여넣으면 됩니다. 비밀번호가 파이프라인 정의에 남으니 시험 후 지우고, 실제 값을 넣은 파일은 repo에 올리지 않습니다.

비밀번호에 `&`, `+`, `=`, 공백 같은 특수문자가 있어도 `--data-urlencode`가 알아서 변환하므로 그대로 두면 됩니다.

## 5. 결과 보기

| 로그 | 의미 | 조치 |
|---|---|---|
| `연결 실패: ... Failed to connect` | 클러스터에서 외부로 못 나감 | 관리자에게 방화벽 허용(`*.veevavault.com:443`) 또는 프록시 정보 요청 |
| `프록시 환경 변수`에 값이 보임 | 프록시를 거치는 환경 | DataStage REST 노드에도 같은 프록시 설정 |
| `연결 성공` 후 `인증 실패: USERNAME_OR_PASSWORD_INCORRECT` | 연결은 됨. 아이디/비밀번호 틀림 | 값 확인 |
| `인증 실패`에 IP·접근 제한 관련 오류 | Veeva 쪽에서 접속 IP 제한 | Veeva 관리자에게 클러스터 외부 IP 허용 요청 |
| `인증 성공` | 연결·인증 모두 정상 | DataStage에서 API 호출 진행 |

## DataStage REST 노드에서 같은 요청을 만들 때

| 항목 | 값 |
|---|---|
| 메서드 | POST |
| URL | `https://Vault호스트/api/v23.3/auth` |
| Header | `Content-Type: application/x-www-form-urlencoded`, `Accept: application/json` |
| Body (raw, x-www-form-urlencoded) | `username=아이디&password=비밀번호` |

- body 값에 **따옴표를 넣지 않습니다.** 따옴표까지 아이디·비밀번호로 전송됩니다.
- 비밀번호의 특수문자는 직접 변환해야 합니다 (`&`→`%26`, `+`→`%2B`, `=`→`%3D`, 공백→`%20`).
- 비밀번호는 암호화 파라미터로 받습니다 (예: `password=#veeva_pw#`).

## 객체 1개 시험: Meta 조회 → VQL 생성 → VQL 호출

[`veeva_vql_test.sh`](veeva_vql_test.sh) — 적재 전에 Meta 조회와 VQL 생성이 문제없는지 확인하는 시험용 스크립트입니다. Run Bash script 노드 하나에 붙여넣고 맨 위 값만 바꿔 실행합니다.

| 단계 | 하는 일 | 로그로 확인할 것 |
|---|---|---|
| 1. 인증 | 로그인 | `인증 성공` |
| 2. Meta 조회 | 객체의 필드 목록, 활성(`active__v`) 여부, 타입 | 전체/활성/비활성 개수, 비활성 필드 이름 |
| 3. VQL 생성 | 활성 필드로 `SELECT ... FROM 객체 PAGESIZE N` | VQL 문장, 길이 |
| 4. VQL 호출 | 첫 페이지 조회 | 전체 건수, 다음 페이지 여부 |
| 5. 결과 확인 | 요청한 필드가 응답에 다 왔는지, 첫 레코드 값 | `요청했는데 안 온 것: 없음` |

- `PRESTO_URL`, `ICEBERG_TABLE`(+ 인증서)을 채우면 **Iceberg 컬럼 순서 기준**으로 VQL을 만들고, Iceberg와 Veeva의 차이(Veeva에 없는 컬럼, 비활성 필드, DDL에 없는 활성 필드)를 보여 줍니다. 비워 두면 Veeva Meta 순서로 만듭니다.
- Iceberg에 적재는 하지 않습니다.
- 시험 후 노드에서 비밀번호와 API 키를 지웁니다.
