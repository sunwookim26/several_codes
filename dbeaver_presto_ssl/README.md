# DBeaver에서 watsonx.data Presto 연결하기 (SSL)

업무 PC의 DBeaver에서 watsonx.data Presto 엔진에 SSL로 접속하는 순서입니다.
명령은 모두 **명령 프롬프트(cmd)** 기준입니다. PowerShell에서는 그대로 동작하지 않는 명령이 있습니다.

> 이 저장소에는 실제 인증서, `.jks` 파일, 도메인, IP, 계정, API 키를 올리지 마세요.

| 순서 | 할 일 | 끝났는지 확인 |
|---|---|---|
| 1 | Presto 외부 주소 찾기 | `...-presto-svc.apps.도메인` 주소 확보 |
| 2 | hosts 파일에 등록 | `curl` 결과가 JSON 또는 `Unauthorized` |
| 3 | SSL 인증서 받기 | `C:\certs\presto.crt` |
| 4 | `presto.jks`로 변환 | `Certificate was added to keystore` |
| 5 | 로그인 방식 확인, API 키 만들기 | 사용자 이름과 API 키 확보 (OpenShift 로그인 계정만) |
| 6 | DBeaver 프록시 예외 등록 | 프록시 우회 목록에 `*.도메인` 추가 |
| 7 | DBeaver 연결 (**PrestoDB** 드라이버) | `SHOW CATALOGS;` 성공, 카탈로그 → 스키마 트리 표시 |

인증서는 접속할 Presto 주소의 것이어야 하므로 주소(1~2)를 먼저 확인합니다.

아래에서 `Presto호스트명`은 1번에서 찾은 주소로 바꿔 씁니다.

---

## 1. Presto 외부 주소 찾기

OpenShift 콘솔에서 확인합니다.

1. `https://console-openshift-console.apps.도메인` 접속
2. 네트워킹 → **경로(Routes)** → 프로젝트를 "모든 프로젝트"로 변경
3. `presto`로 검색
4. **위치** 열의 주소에서 `https://`와 뒤의 `/`를 뺀 부분이 Presto호스트명

비슷한 주소가 많으니 구분합니다.

| 주소 | 용도 | DBeaver에서 사용 |
|---|---|---|
| `...-presto-svc.apps.도메인` (경로의 위치) | Presto 외부 주소 | **O** |
| watsonx.data 인스턴스 세부사항의 호스트 | 콘솔 주소 | X (404 발생) |
| 엔진 세부정보의 `....svc` 주소 | 클러스터 내부 전용 | X (호스트를 찾을 수 없음) |
| `:6443` 주소 | OpenShift API | X |

경로에 Presto가 없으면 담당자에게 Presto 엔진의 외부용 Route 생성을 요청합니다.

## 2. hosts 파일에 Presto 주소 등록

사내 DNS에 없는 주소라서 PC에 직접 등록합니다. 콘솔 주소와 같은 IP를 씁니다.

### 2-1. 콘솔 주소의 IP 확인

붙여넣고 Enter → `URL:`이 나오면 watsonx.data 콘솔 주소를 `https://`까지 전부 붙여넣습니다.

```bat
powershell -NoProfile -Command "$u=[uri](Read-Host 'URL').Trim(); 'HOST  : '+$u.Host; 'PROXY : '+[Net.WebRequest]::GetSystemWebProxy().GetProxy($u); 'IP    : '+([Net.Dns]::GetHostAddresses($u.Host) -join ', ')"
```

hosts 파일에 콘솔 주소가 이미 있으면 그 줄의 IP를 쓰면 됩니다.

### 2-2. hosts 수정

메모장을 **관리자 권한으로 실행** → `C:\Windows\System32\drivers\etc\hosts` 열기(파일 형식: 모든 파일) → 맨 아래에 한 줄 추가 후 저장

```text
콘솔의_IP    Presto호스트명
```

`https://`와 포트는 넣지 않습니다. `nslookup`은 hosts 파일을 보지 않으므로 확인은 2-3으로 합니다.

### 2-3. 확인

```bat
curl.exe -k https://Presto호스트명/v1/info
```

| 결과 | 의미 |
|---|---|
| `nodeVersion`이 든 JSON | 정상 |
| `Unauthorized` (401) | 정상. 계정 없이 호출해서 나오는 응답 |
| `could not resolve host` | hosts에 저장되지 않았거나 주소 오타 |
| `404` | Presto 주소가 아님. 1번 다시 확인 |
| `503` | 경로 주소가 틀렸거나 Presto 엔진이 꺼져 있음. DBeaver에서만 나면 6번(프록시) |
| 시간 초과 | 네트워크 차단. 담당자에게 문의 |

`-k`는 인증서 검증을 건너뛰는 확인용 옵션입니다. 이 명령에 계정은 넣지 않습니다.

## 3. SSL 인증서 받기

Presto 서버가 실제로 보내는 인증서를 명령으로 받아 저장합니다. 로그인은 필요 없습니다.

```bat
mkdir C:\certs
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -printcert -rfc -sslserver Presto호스트명:443 > C:\certs\presto.crt
```

폴더가 이미 있다고 나오면 무시합니다. 저장된 내용을 확인합니다.

```bat
type C:\certs\presto.crt
```

아래 모양이면 정상입니다. 묶음이 2개 이상이어도 괜찮습니다.

```text
-----BEGIN CERTIFICATE-----
...
-----END CERTIFICATE-----
```

다른 인증서와 헷갈리지 않게 주의합니다.

| 인증서 | 사용 |
|---|---|
| 위 명령으로 받은 것 | **O** |
| OpenShift 경로 화면의 "대상 CA 인증서" | X (OpenShift가 내부에서 Presto를 확인할 때 쓰는 것) |
| 인프라 관리자 / 인스턴스 세부사항의 인증서 | 외부 주소의 인증서와 다를 수 있어 위 명령을 권장 |

## 4. 인증서를 presto.jks로 변환

DBeaver의 Presto 드라이버는 `.crt`를 바로 읽지 못해서 변환합니다.

### 4-1. 기존 파일 삭제

```bat
del C:\certs\presto.jks
```

파일을 찾을 수 없다고 나오면 무시합니다.

### 4-2. 변환

```bat
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto -file C:\certs\presto.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

`Certificate was added to keystore`가 나오면 성공입니다.

### 4-3. 확인 (선택)

```bat
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -list -keystore C:\certs\presto.jks -storepass changeit
```

`presto, ..., trustedCertEntry`가 보이면 정상입니다.

- `presto.jks`는 메모장으로 열면 깨져 보이는 게 정상입니다. 열어서 저장하면 손상되니 열지 마세요.
- `-J-Duser.language=en`은 한국어 메시지 출력 중 나는 오류(`IllegalFormatConversionException`)를 피하려고 넣었습니다.

## 5. 로그인 방식 확인, API 키 만들기

watsonx.data 콘솔에 **어떤 방식으로 로그인하는지**에 따라 DBeaver에 넣는 값이 다릅니다.

| 콘솔 로그인 방식 | DBeaver 사용자 이름 | DBeaver 비밀번호 |
|---|---|---|
| IBM 로그인 (아이디/비밀번호) | 콘솔 사용자 이름 | 콘솔 비밀번호 |
| **OpenShift 로그인** | `ibmlhapikey_사용자이름` | **API 키** |

OpenShift 로그인 계정은 콘솔에서는 쿼리가 되어도 DBeaver에서 비밀번호로는 접속되지 않습니다(`cannot get token`).

### API 키 만들기 (OpenShift 로그인 계정)

1. 아래 주소를 **내 계정**으로 열기 (watsonx.data 주소에서 `/watsonx-data/...`를 지우고 `/zen/`)

   ```text
   https://cpd주소/zen/
   ```

2. 오른쪽 위 사람 아이콘 → 이름이 내 계정인지 확인
3. 프로필 및 설정 → API 키 → 새 키 생성 → 생성 → 복사
4. 같은 화면에서 **사용자 이름** 확인

- 키는 만들 때만 볼 수 있으니 안전한 곳에 보관합니다.
- 새 키를 만들면 기존 키는 못 쓰게 됩니다. 다른 곳에서 쓰는 키가 있는지 먼저 확인합니다.
- 관리자 계정으로 만들지 않습니다.

사용자 이름 접두어는 전부 소문자이고, `ibm` 다음 글자는 소문자 L입니다.

```text
ibmlhapikey_
```

## 6. DBeaver 프록시 예외 등록

회사 프록시를 거치면 내부 주소로 가는 쿼리가 막혀 오류가 납니다. 연결 테스트는 성공하는데, 카탈로그 목록을 펼치거나 쿼리를 실행할 때 `Error starting query at ... JSON response ... 503 Service Unavailable`가 나면 이 경우입니다.

1. DBeaver 메뉴 **창(Window) → 환경설정(Preferences)**
2. **연결(Connections) → 네트워크 연결(Network Connections)**
3. **프록시 우회(Proxy bypass)** 에 호스트 추가

```text
*.도메인
```

`도메인`은 Presto호스트명의 회사 도메인 부분입니다(예: `presto-svc.apps.xxx.도메인`이면 `*.도메인`). 적용 후 DBeaver를 재시작합니다.

## 7. DBeaver 연결

1. hosts를 바꿨다면 DBeaver 재시작
2. 새 연결 → **PrestoDB** → 연결 방식 **URL** 선택
   - 목록에 비슷한 **PrestoSQL**(또는 Presto)도 있으니 주의합니다. PrestoSQL로 만들면 접속은 되지만 카탈로그 → 스키마 트리가 나오지 않고 `call_center`, `catalog_page` 같은 샘플(TPC-DS) 테이블만 잔뜩 펼쳐집니다.
   - 이미 PrestoSQL로 만들었다면 고치지 말고 **PrestoDB로 새 연결**을 만듭니다.
3. 아래 URL 입력

```text
jdbc:presto://Presto호스트명:443?SSL=true&SSLTrustStorePath=C:/certs/presto.jks&SSLTrustStorePassword=changeit
```

4. 사용자 이름/비밀번호: 5번 표의 값
5. **드라이버 속성 탭의 SSL 항목은 비워 두기** (URL과 양쪽에 있으면 오류)

### 접속 확인

연결 테스트가 성공으로 나와도 실제로는 접속되지 않은 경우가 있습니다. SQL 편집기에서 쿼리가 실행되어야 접속된 것입니다.

```sql
SHOW CATALOGS;
```

```sql
SHOW SCHEMAS FROM raw_iceberg;
```

카탈로그는 URL에 넣지 않아도 됩니다. 넣으려면 포트 뒤에 `/카탈로그`를 붙입니다. (`...:443/raw_iceberg?SSL=true&...`)

---

## 오류별 조치

| 오류 | 원인과 조치 |
|---|---|
| `could not resolve host`, `UnknownHost` | hosts 등록 안 됨 또는 `.svc` 내부 주소 사용 → 1~2번 |
| 연결은 되는데 펼치거나 쿼리할 때 `Error starting query ... 503 Service Unavailable` | 회사 프록시를 거침 → 6번 프록시 우회 등록 후 DBeaver 재시작 |
| 카탈로그 트리 없이 `call_center`, `catalog_page` 등 샘플 테이블만 보임 | PrestoSQL 드라이버로 만든 연결 → 7번처럼 **PrestoDB**로 새 연결 |
| `JSON response ... 404 Not Found` | 콘솔 주소로 접속함 → 1번의 Presto 주소로 변경 |
| `rejects tag type 45` | `SSLTrustStorePath`에 `.crt`를 넣음 → `.jks` 경로로 변경 |
| `SSLTrustStorePassword is not allowed` | `SSL` 또는 `SSLTrustStorePath`가 비어 있음 → 7번 URL 그대로 사용 |
| `both in argument and url` | URL과 드라이버 속성에 같은 항목이 있음 → 드라이버 속성(연결 편집, Driver Settings 둘 다)에서 삭제하거나 새 연결로 만들기 |
| `PKIX path building failed` | 다른 주소의 인증서를 씀 → 3~4번 다시. 그래도 같으면 아래 "CA 인증서 추가" |
| `Hostname ... not verified` | 인증서와 접속 주소가 다름 → Presto호스트명으로 접속하고 3~4번 다시 |
| `keystore password was incorrect` | `SSLTrustStorePassword` 값 확인 |
| `401`, `Unauthorized` (DBeaver) | 사용자 이름/비밀번호가 비었거나 틀림 → 5번 표대로 다시 입력 |
| `AMSAccessDeniedException: cannot get token` | OpenShift 로그인 계정으로 비밀번호를 넣음 → 5번의 API 키 사용. API 키인데도 나오면 사용자 이름의 대소문자와 접두어 확인 |
| `Access Denied: Cannot ...` | 로그인은 성공. 카탈로그/테이블 권한 요청 |
| keytool에서 `지정된 경로를 찾을 수 없습니다` | `where /r "%LOCALAPPDATA%" keytool.exe` 또는 `where /r "C:\Program Files" keytool.exe`로 위치를 찾아 경로 수정 |
| `alias <presto> already exists` | 4-1부터 다시 |

### CA 인증서 추가

`presto.crt`에 BEGIN/END 묶음이 2개 있어도 4-2 명령은 첫 번째만 등록합니다.
두 번째 묶음을 `C:\certs\presto-ca.crt`로 따로 저장한 뒤 실행합니다.

```bat
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto-ca -file C:\certs\presto-ca.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

### 서버 인증서가 갱신됐을 때

3번부터 다시 합니다.
