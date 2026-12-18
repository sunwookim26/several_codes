# DBeaver에서 watsonx.data Presto 연결하기 (SSL)

업무 PC의 DBeaver에서 watsonx.data Presto 엔진에 SSL로 접속하는 순서입니다.
아래 명령은 **명령 프롬프트(cmd)** 에 그대로 복사해 붙여넣어 실행하면 됩니다. PowerShell에서는 동작하지 않는 명령이 있습니다.

## 주소 목록

| 항목 | 주소 |
|---|---|
| OpenShift 콘솔 | `OpenShift콘솔주소` |
| watsonx.data 콘솔 | `콘솔주소` |
| 콘솔 IP | `콘솔IP` |
| Presto 엔진 (presto802) | `PRESTO주소` |
| Presto 엔진 (presto890) | |
| 프록시 우회 도메인 | `*.회사도메인` |

엔진을 바꿔 접속할 때는 2~4번과 7번을 그 엔진 주소로 다시 합니다. 인증서는 엔진마다 따로 받아야 합니다.

> 원본은 공개 repo에 있습니다. 실제 주소를 넣은 파일은 사내에서만 공유하세요. 인증서, `.jks` 파일, 계정, API 키는 어디에도 공유하지 않습니다.

## 순서

| 순서 | 할 일 | 끝났는지 확인 |
|---|---|---|
| 1 | Presto 외부 주소 확인 | 위 주소 목록에 있음 (새 엔진만 확인) |
| 2 | hosts 파일에 등록 | `curl` 결과가 JSON 또는 `Unauthorized` |
| 3 | SSL 인증서 받기 | `C:\certs\presto.crt` |
| 4 | `presto.jks`로 변환 | `Certificate was added to keystore` |
| 5 | 로그인 방식 확인, API 키 만들기 | 사용자 이름과 API 키 확보 |
| 6 | DBeaver 프록시 예외 등록 | 프록시 우회 목록에 도메인 추가 |
| 7 | DBeaver 연결 (**PrestoDB** 드라이버) | `SHOW CATALOGS;` 성공, 카탈로그 → 스키마 트리 표시 |

---

## 1. Presto 외부 주소 확인

주소 목록에 없는 엔진만 OpenShift 콘솔에서 확인합니다.

1. OpenShift 콘솔 접속 (왼쪽 메뉴가 홈, 워크로드, 네트워킹, 스토리지... 인 화면)
2. 왼쪽 위 화면 전환이 **관리자(Administrator)** 인지 확인
3. **네트워킹 → 경로(Routes)** → 위쪽 프로젝트를 **"모든 프로젝트"** 로 변경
4. 검색창에 `presto` 입력
5. 엔진 이름의 **위치** 열 주소에서 `https://`와 뒤의 `/`를 뺀 부분이 Presto 주소

| 주소 | 용도 | DBeaver에서 사용 |
|---|---|---|
| `...-presto-svc.apps...` (경로의 위치) | Presto 외부 주소 | **O** |
| watsonx.data 인스턴스 세부사항의 호스트 | 콘솔 주소 | X (404 발생) |
| 엔진 세부정보의 `....svc` 주소 | 클러스터 내부 전용 | X (호스트를 찾을 수 없음) |
| `:6443` 주소 | OpenShift API | X |

**경로 목록에 엔진이 없으면** 그 엔진은 PC에서 접속할 수 없습니다(주소를 추측해 넣으면 503). 담당자에게 외부용 Route 생성을 요청합니다.

## 2. hosts 파일에 Presto 주소 등록

사내 DNS에 없는 주소라서 PC에 직접 등록합니다.

메모장을 **관리자 권한으로 실행** → `C:\Windows\System32\drivers\etc\hosts` 열기(파일 형식: 모든 파일) → 맨 아래에 아래 줄을 붙여넣고 저장

```text
콘솔IP    PRESTO주소
```

엔진이 여러 개면 엔진마다 한 줄씩 추가합니다(IP는 같음).

### 확인

```bat
curl.exe -k https://PRESTO주소/v1/info
```

| 결과 | 의미 |
|---|---|
| `nodeVersion`이 든 JSON | 정상 |
| `Unauthorized` (401) | 정상. 계정 없이 호출해서 나오는 응답 |
| `could not resolve host` | hosts에 저장되지 않았거나 주소 오타 |
| `404` | Presto 주소가 아님. 1번 다시 확인 |
| `503` | 그 엔진의 경로(Route)가 없음 → 1번 마지막 문단 |
| 시간 초과 | 네트워크 차단. 담당자에게 문의 |

## 3. SSL 인증서 받기

```bat
mkdir C:\certs
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -printcert -rfc -sslserver PRESTO주소:443 > C:\certs\presto.crt
type C:\certs\presto.crt
```

- 폴더가 이미 있다고 나오면 무시합니다.
- `-----BEGIN CERTIFICATE-----` ~ `-----END CERTIFICATE-----`가 보이면 정상입니다. 묶음이 2개 이상이어도 괜찮습니다.
- `지정된 경로를 찾을 수 없습니다`가 나오면 맨 아래 오류표의 keytool 항목을 봅니다.

OpenShift 경로 화면의 "대상 CA 인증서"나 인프라 관리자의 인증서가 아니라, 위 명령으로 받은 인증서를 씁니다.

## 4. 인증서를 presto.jks로 변환

DBeaver의 Presto 드라이버는 `.crt`를 바로 읽지 못해서 변환합니다.

```bat
del C:\certs\presto.jks
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto -file C:\certs\presto.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

- 첫 줄에서 파일을 찾을 수 없다고 나오면 무시합니다.
- `Certificate was added to keystore`가 나오면 성공입니다.
- `presto.jks`는 메모장으로 열지 마세요. 저장하면 손상됩니다.

## 5. 로그인 방식 확인, API 키 만들기

watsonx.data 콘솔에 **어떤 방식으로 로그인하는지**에 따라 DBeaver에 넣는 값이 다릅니다.

| 콘솔 로그인 방식 | DBeaver 사용자 이름 | DBeaver 비밀번호 |
|---|---|---|
| IBM 로그인 (아이디/비밀번호) | 콘솔 사용자 이름 | 콘솔 비밀번호 |
| **OpenShift 로그인** | `ibmlhapikey_사용자이름` | **API 키** |

### API 키 만들기 (OpenShift 로그인 계정)

1. 브라우저에서 **내 계정**으로 `https://콘솔주소/zen/` 열기
2. 오른쪽 위 사람 아이콘 → 이름이 내 계정인지 확인
3. 프로필 및 설정 → API 키 → 새 키 생성 → 생성 → 복사
4. 같은 화면에서 **사용자 이름** 확인

- 키는 만들 때만 볼 수 있으니 안전한 곳에 보관합니다.
- **새 키를 만들면 기존 키는 못 쓰게 됩니다.** 다른 곳에서 쓰는 키가 있는지 먼저 확인합니다.
- 접두어 `ibmlhapikey_`는 전부 소문자이고, `ibm` 다음 글자는 소문자 L입니다.

## 6. DBeaver 프록시 예외 등록

1. DBeaver 메뉴 **창(Window) → 환경설정(Preferences)**
2. **연결(Connections) → 네트워크 연결(Network Connections)**
3. **프록시 우회(Proxy bypass)** 에 추가

```text
*.회사도메인
```

4. 적용 후 DBeaver 재시작

안 하면 연결 테스트는 성공해도 카탈로그를 펼치거나 쿼리할 때 `503 Service Unavailable`이 납니다.

## 7. DBeaver 연결

1. hosts를 바꿨다면 DBeaver 재시작
2. 새 연결 → **PrestoDB** → 연결 방식 **URL** 선택
   - **PrestoSQL**(또는 Presto)과 헷갈리지 마세요. PrestoSQL로 만들면 카탈로그 트리 없이 `call_center`, `catalog_page` 같은 샘플 테이블만 보입니다. 이미 만들었다면 PrestoDB로 새로 만듭니다.
3. URL 입력

```text
jdbc:presto://PRESTO주소:443?SSL=true&SSLTrustStorePath=C:/certs/presto.jks&SSLTrustStorePassword=changeit
```

4. 사용자 이름/비밀번호: 5번 표의 값
5. **드라이버 속성 탭의 SSL 항목은 비워 두기** (URL과 양쪽에 있으면 오류)
6. 연결 이름은 엔진을 알 수 있게 짓습니다 (예: `wxd-presto802`)

### 접속 확인

연결 테스트 성공만으로는 부족합니다. SQL 편집기에서 실행해 봅니다.

```sql
SHOW CATALOGS;
```

쓰려는 카탈로그(예: `iceberg`)가 목록에 없으면 그 엔진에 카탈로그가 연결되지 않은 것입니다.

---

## 오류별 조치

| 오류 | 원인과 조치 |
|---|---|
| `could not resolve host`, `UnknownHost` | hosts 등록 안 됨 또는 `.svc` 내부 주소 사용 → 1~2번 |
| `JSON response ... 404 Not Found` | 콘솔 주소로 접속함 → Presto 주소로 변경 |
| 연결은 되는데 펼치거나 쿼리할 때 `503 Service Unavailable` | 프록시를 거침 → 6번. curl도 503이면 그 엔진의 경로(Route)가 없음 → 1번 마지막 문단 |
| 카탈로그 트리 없이 `call_center`, `catalog_page` 등만 보임 | PrestoSQL 드라이버 → **PrestoDB**로 새 연결 |
| `rejects tag type 45` | `SSLTrustStorePath`에 `.crt`를 넣음 → `.jks` 경로로 변경 |
| `SSLTrustStorePassword is not allowed` | `SSL` 또는 `SSLTrustStorePath`가 비어 있음 → 7번 URL 그대로 사용 |
| `both in argument and url` | URL과 드라이버 속성에 같은 항목이 있음 → 드라이버 속성에서 삭제하거나 새 연결로 만들기 |
| `PKIX path building failed` | 다른 엔진의 인증서를 씀 → 3~4번 다시. 그래도 같으면 아래 "CA 인증서 추가" |
| `Hostname ... not verified` | 인증서와 접속 주소가 다름 → 같은 Presto 주소로 3~4번 다시 |
| `keystore password was incorrect` | `SSLTrustStorePassword` 값 확인 |
| `401`, `Unauthorized` (DBeaver) | 사용자 이름/비밀번호가 비었거나 틀림 → 5번 표대로 다시 입력 |
| `AMSAccessDeniedException: cannot get token` | OpenShift 로그인 계정으로 비밀번호를 넣음 → API 키 사용. 키인데도 나오면 사용자 이름의 대소문자와 접두어 확인 |
| `Access Denied: Cannot ...` | 로그인은 성공. 카탈로그/테이블 권한 요청 |
| keytool에서 `지정된 경로를 찾을 수 없습니다` | `where /r "%LOCALAPPDATA%" keytool.exe` 또는 `where /r "C:\Program Files" keytool.exe`로 찾아 명령의 경로를 바꿈 |
| `alias <presto> already exists` | 4번 처음부터 다시 |

### CA 인증서 추가

`presto.crt`에 BEGIN/END 묶음이 2개 있어도 4번 명령은 첫 번째만 등록합니다. 두 번째 묶음을 `C:\certs\presto-ca.crt`로 따로 저장한 뒤 실행합니다.

```bat
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto-ca -file C:\certs\presto-ca.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

### 서버 인증서가 갱신됐을 때

3번부터 다시 합니다.
