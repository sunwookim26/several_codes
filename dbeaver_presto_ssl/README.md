# DBeaver에서 watsonx.data Presto 연결하기 (SSL)

업무 PC의 DBeaver에서 watsonx.data Presto 엔진에 SSL로 접속하는 순서입니다.
명령은 모두 **명령 프롬프트(cmd)** 기준입니다. PowerShell에서는 그대로 동작하지 않는 명령이 있습니다.

## 0. 값 입력 (여기만 고치면 됨)

아래 블록의 `여기에_입력`만 실제 값으로 바꿔 두세요. 나머지 명령은 이 값을 그대로 가져다 쓰므로 고칠 필요가 없습니다.

```bat
set PRESTO_HOST=여기에_입력
set CONSOLE_HOST=여기에_입력
set CONSOLE_IP=여기에_입력
set DOMAIN=여기에_입력
set OCP_CONSOLE=여기에_입력
```

| 이름 | 뜻 | 예시 모양 |
|---|---|---|
| `PRESTO_HOST` | Presto 엔진 외부 주소 (1번에서 확인) | `ibm-lh-lakehouse-presto802-presto-svc-....apps.xxx.도메인` |
| `CONSOLE_HOST` | watsonx.data 콘솔 주소 | `cpd-....apps.xxx.도메인` |
| `CONSOLE_IP` | 콘솔 주소의 IP (2-1에서 확인) | `10.x.x.x` |
| `DOMAIN` | 회사 도메인 (프록시 우회용) | `도메인.com` |
| `OCP_CONSOLE` | OpenShift 콘솔 주소 | `console-openshift-console.apps.xxx.도메인` |

**사용법**

1. cmd 창을 열고 위 블록을 통째로 붙여넣고 Enter
2. 그다음부터 아래 명령들을 **같은 cmd 창에서** 그대로 복사해 실행
3. cmd 창을 닫았다가 새로 열면 1번부터 다시 (값은 창을 닫으면 사라짐)

- `=` 앞뒤에 띄어쓰기를 넣지 않습니다. `https://`, 끝의 `/`, 따옴표도 넣지 않습니다.
- 엔진이 여러 개면 `PRESTO_HOST`만 바꿔서 2~4번과 7번을 다시 합니다. 인증서는 엔진마다 따로 받아야 합니다.

> 원본은 공개 repo에 있습니다. 실제 값을 넣은 파일은 공개 repo에 올리지 말고 사내에서만 공유하세요. 인증서, `.jks` 파일, 계정, API 키는 어디에도 공유하지 않습니다.

## 순서

| 순서 | 할 일 | 끝났는지 확인 |
|---|---|---|
| 1 | Presto 외부 주소 찾기 | `PRESTO_HOST` 확보 |
| 2 | hosts 파일에 등록 | `curl` 결과가 JSON 또는 `Unauthorized` |
| 3 | SSL 인증서 받기 | `C:\certs\presto.crt` |
| 4 | `presto.jks`로 변환 | `Certificate was added to keystore` |
| 5 | 로그인 방식 확인, API 키 만들기 | 사용자 이름과 API 키 확보 |
| 6 | DBeaver 프록시 예외 등록 | 프록시 우회 목록에 회사 도메인 추가 |
| 7 | DBeaver 연결 (**PrestoDB** 드라이버) | `SHOW CATALOGS;` 성공, 카탈로그 → 스키마 트리 표시 |

인증서는 접속할 Presto 주소의 것이어야 하므로 주소(1~2)를 먼저 확인합니다.

---

## 1. Presto 외부 주소 찾기

OpenShift 콘솔에서 확인합니다. watsonx.data 콘솔이 아니라 OpenShift 콘솔입니다.

1. 0번에 입력한 `OCP_CONSOLE` 주소로 접속 (왼쪽 메뉴가 홈, 워크로드, 네트워킹, 스토리지... 인 화면)
2. 왼쪽 위 화면 전환이 **관리자(Administrator)** 인지 확인
3. **네트워킹 → 경로(Routes)** → 위쪽 프로젝트를 **"모든 프로젝트"** 로 변경
4. 검색창에 `presto` 입력
5. 쓰려는 엔진 이름(예: presto802)의 **위치** 열 주소에서 `https://`와 뒤의 `/`를 뺀 부분이 `PRESTO_HOST` → 0번 블록에 입력

비슷한 주소가 많으니 구분합니다.

| 주소 | 용도 | DBeaver에서 사용 |
|---|---|---|
| `...-presto-svc.apps...` (경로의 위치) | Presto 외부 주소 | **O** |
| watsonx.data 인스턴스 세부사항의 호스트 | 콘솔 주소 | X (404 발생) |
| 엔진 세부정보의 `....svc` 주소 | 클러스터 내부 전용 | X (호스트를 찾을 수 없음) |
| `:6443` 주소 | OpenShift API | X |

**경로 목록에 쓰려는 엔진이 없으면** 그 엔진은 PC에서 접속할 수 없습니다(주소를 추측해 넣으면 503). 담당자에게 그 엔진의 외부용 Route 생성을 요청합니다. DataStage·파이프라인은 클러스터 안에서 접속하므로 Route가 없어도 동작합니다.

## 2. hosts 파일에 Presto 주소 등록

사내 DNS에 없는 주소라서 PC에 직접 등록합니다. 콘솔 주소와 같은 IP를 씁니다.

### 2-1. 콘솔 주소의 IP 확인

```bat
powershell -NoProfile -Command "[Net.Dns]::GetHostAddresses('%CONSOLE_HOST%') -join ', '"
```

나온 IP를 0번 블록의 `CONSOLE_IP`에 넣고, 블록을 다시 붙여넣습니다. hosts 파일에 콘솔 주소가 이미 있으면 그 줄의 IP를 써도 됩니다.

### 2-2. hosts 수정

먼저 추가할 한 줄을 출력합니다.

```bat
echo %CONSOLE_IP%    %PRESTO_HOST%
```

메모장을 **관리자 권한으로 실행** → `C:\Windows\System32\drivers\etc\hosts` 열기(파일 형식: 모든 파일) → 출력된 줄을 맨 아래에 붙여넣고 저장

엔진이 여러 개면 엔진마다 한 줄씩 추가합니다(IP는 같음). `nslookup`은 hosts 파일을 보지 않으므로 확인은 2-3으로 합니다.

### 2-3. 확인

```bat
curl.exe -k https://%PRESTO_HOST%/v1/info
```

| 결과 | 의미 |
|---|---|
| `nodeVersion`이 든 JSON | 정상 |
| `Unauthorized` (401) | 정상. 계정 없이 호출해서 나오는 응답 |
| `could not resolve host` | hosts에 저장되지 않았거나 주소 오타 |
| `404` | Presto 주소가 아님. 1번 다시 확인 |
| `503` | 그 주소의 경로(Route)가 없음 → 1번 마지막 문단 |
| 시간 초과 | 네트워크 차단. 담당자에게 문의 |

`-k`는 인증서 검증을 건너뛰는 확인용 옵션입니다. 이 명령에 계정은 넣지 않습니다.

## 3. SSL 인증서 받기

Presto 서버가 실제로 보내는 인증서를 명령으로 받아 저장합니다. 로그인은 필요 없습니다.

```bat
mkdir C:\certs
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -printcert -rfc -sslserver %PRESTO_HOST%:443 > C:\certs\presto.crt
```

폴더가 이미 있다고 나오면 무시합니다. `지정된 경로를 찾을 수 없습니다`가 나오면 맨 아래 오류표의 keytool 항목을 봅니다. 저장된 내용을 확인합니다.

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
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto -file C:\certs\presto.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

`Certificate was added to keystore`가 나오면 성공입니다.

### 4-3. 확인 (선택)

```bat
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -list -keystore C:\certs\presto.jks -storepass changeit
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

1. 아래 명령으로 나온 주소를 브라우저에서 **내 계정**으로 열기

   ```bat
   echo https://%CONSOLE_HOST%/zen/
   ```

2. 오른쪽 위 사람 아이콘 → 이름이 내 계정인지 확인
3. 프로필 및 설정 → API 키 → 새 키 생성 → 생성 → 복사
4. 같은 화면에서 **사용자 이름** 확인

- 키는 만들 때만 볼 수 있으니 안전한 곳에 보관합니다.
- **새 키를 만들면 기존 키는 못 쓰게 됩니다.** 파이프라인 등 다른 곳에서 쓰는 키가 있는지 먼저 확인합니다.
- 관리자 계정이나 공용 계정으로 만들지 않습니다.

사용자 이름 접두어는 전부 소문자이고, `ibm` 다음 글자는 소문자 L입니다.

```text
ibmlhapikey_
```

## 6. DBeaver 프록시 예외 등록

회사 프록시를 거치면 Presto로 가는 쿼리가 막힙니다. 연결 테스트는 성공하는데 카탈로그 목록을 펼치거나 쿼리를 실행할 때 `Error starting query at ... JSON response ... 503 Service Unavailable`가 나면 이 경우입니다.

1. DBeaver 메뉴 **창(Window) → 환경설정(Preferences)**
2. **연결(Connections) → 네트워크 연결(Network Connections)**
3. **프록시 우회(Proxy bypass)** 에 아래 명령으로 나온 값 추가

```bat
echo *.%DOMAIN%
```

4. 적용 후 DBeaver 재시작

## 7. DBeaver 연결

1. hosts를 바꿨다면 DBeaver 재시작
2. 새 연결 → **PrestoDB** → 연결 방식 **URL** 선택
   - 목록에 비슷한 **PrestoSQL**(또는 Presto)도 있으니 주의합니다. PrestoSQL로 만들면 접속은 되지만 카탈로그 → 스키마 트리가 나오지 않고 `call_center`, `catalog_page` 같은 샘플(TPC-DS) 테이블만 펼쳐집니다.
   - 이미 PrestoSQL로 만들었다면 고치지 말고 **PrestoDB로 새 연결**을 만듭니다.
3. 아래 명령으로 나온 URL 입력

```bat
echo jdbc:presto://%PRESTO_HOST%:443?SSL=true^&SSLTrustStorePath=C:/certs/presto.jks^&SSLTrustStorePassword=changeit
```

`^`는 cmd에서 `&`를 출력하기 위한 표시라 결과에는 나오지 않습니다.

4. 사용자 이름/비밀번호: 5번 표의 값
5. **드라이버 속성 탭의 SSL 항목은 비워 두기** (URL과 양쪽에 있으면 오류)
6. 연결 이름은 엔진을 알 수 있게 짓습니다 (예: `wxd-presto802`)

### 접속 확인

연결 테스트가 성공으로 나와도 실제로는 쿼리가 안 되는 경우가 있습니다. SQL 편집기에서 쿼리가 실행되어야 접속된 것입니다.

```sql
SHOW CATALOGS;
```

```sql
SHOW SCHEMAS FROM iceberg;
```

쓰려는 카탈로그(예: `iceberg`)가 목록에 없으면 그 엔진에 카탈로그가 연결되지 않은 것입니다. watsonx.data 콘솔 인프라 관리 프로그램에서 엔진에 연결된 카탈로그를 확인합니다.

---

## 오류별 조치

| 오류 | 원인과 조치 |
|---|---|
| `could not resolve host`, `UnknownHost` | hosts 등록 안 됨 또는 `.svc` 내부 주소 사용 → 1~2번 |
| `JSON response ... 404 Not Found` | 콘솔 주소로 접속함 → 1번의 Presto 주소로 변경 |
| 연결은 되는데 펼치거나 쿼리할 때 `503 Service Unavailable` | 회사 프록시를 거침 → 6번. curl(2-3)도 503이면 그 엔진의 경로(Route)가 없음 → 1번 마지막 문단 |
| 카탈로그 트리 없이 `call_center`, `catalog_page` 등만 보임 | PrestoSQL 드라이버로 만든 연결 → 7번처럼 **PrestoDB**로 새 연결 |
| `rejects tag type 45` | `SSLTrustStorePath`에 `.crt`를 넣음 → `.jks` 경로로 변경 |
| `SSLTrustStorePassword is not allowed` | `SSL` 또는 `SSLTrustStorePath`가 비어 있음 → 7번 URL 그대로 사용 |
| `both in argument and url` | URL과 드라이버 속성에 같은 항목이 있음 → 드라이버 속성(연결 편집, Driver Settings 둘 다)에서 삭제하거나 새 연결로 만들기 |
| `PKIX path building failed` | 다른 엔진·주소의 인증서를 씀 → 3~4번 다시. 그래도 같으면 아래 "CA 인증서 추가" |
| `Hostname ... not verified` | 인증서와 접속 주소가 다름 → `PRESTO_HOST` 주소로 접속하고 3~4번 다시 |
| `keystore password was incorrect` | `SSLTrustStorePassword` 값 확인 |
| `401`, `Unauthorized` (DBeaver) | 사용자 이름/비밀번호가 비었거나 틀림 → 5번 표대로 다시 입력 |
| `AMSAccessDeniedException: cannot get token` | OpenShift 로그인 계정으로 비밀번호를 넣음 → 5번의 API 키 사용. API 키인데도 나오면 사용자 이름의 대소문자와 접두어 확인 |
| `Access Denied: Cannot ...` | 로그인은 성공. 카탈로그/테이블 권한 요청 |
| keytool에서 `지정된 경로를 찾을 수 없습니다` | DBeaver가 다른 곳에 설치됨 → `where /r "%LOCALAPPDATA%" keytool.exe` 또는 `where /r "C:\Program Files" keytool.exe`로 찾아 명령의 경로를 바꿈 |
| `alias <presto> already exists` | 4-1부터 다시 |

### CA 인증서 추가

`presto.crt`에 BEGIN/END 묶음이 2개 있어도 4-2 명령은 첫 번째만 등록합니다.
두 번째 묶음을 `C:\certs\presto-ca.crt`로 따로 저장한 뒤 실행합니다.

```bat
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto-ca -file C:\certs\presto-ca.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

### 서버 인증서가 갱신됐을 때

3번부터 다시 합니다.
