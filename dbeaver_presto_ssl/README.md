# DBeaver에서 watsonx.data Presto 연결하기 (SSL)

업무 PC의 DBeaver에서 watsonx.data Presto 엔진에 SSL로 접속하는 순서입니다.
아래 명령은 **명령 프롬프트(cmd)** 에 그대로 복사해 붙여넣어 실행하면 됩니다. PowerShell에서는 동작하지 않는 명령이 있습니다.

> 인증서, `.jks` 파일은 사내에서만 공유하세요. 계정, API 키는 어디에도 공유하지 않습니다.

## 순서

| 순서 | 할 일 | 끝났는지 확인 |
|---|---|---|
| 1 | hosts 파일에 등록 | `curl` 결과가 JSON 또는 `Unauthorized` |
| 2 | SSL 인증서 저장 | `C:\certs\presto.crt` |
| 3 | `presto.jks`로 변환 | `Certificate was added to keystore` |
| 4 | 로그인 방식 확인, API 키 만들기 | 사용자 이름과 API 키 확보 |
| 5 | DBeaver 프록시 예외 등록 | 프록시 우회 목록에 도메인 추가 |
| 6 | DBeaver 연결 (**PrestoDB** 드라이버) | `SHOW CATALOGS;` 성공, 카탈로그 → 스키마 트리 표시 |

---

## 1. hosts 파일에 Presto 주소 등록

메모장을 **관리자 권한으로 실행** → `C:\Windows\System32\drivers\etc\hosts` 열기(파일 형식: 모든 파일) → 맨 아래에 아래 줄을 붙여넣고 저장

```text
(여기에 입력)
```

### 확인

```bat
curl.exe -k https://PRESTO주소/v1/info
```

| 결과 | 의미 |
|---|---|
| `nodeVersion`이 든 JSON | 정상 |
| `Unauthorized` (401) | 정상. 계정 없이 호출해서 나오는 응답 |
| `could not resolve host` | hosts에 저장되지 않았거나 주소 오타 |
| `404` | Presto 주소가 아님. 주소 다시 확인 |
| `503` | 그 엔진의 외부 경로(Route)가 없음. 담당자에게 문의 |
| 시간 초과 | 네트워크 차단. 담당자에게 문의 |

## 2. SSL 인증서 저장

```bat
mkdir C:\certs
notepad C:\certs\presto.crt
```

메모장이 열리고 새 파일을 만들지 물으면 **예** → 아래 인증서를 전부(BEGIN ~ END 줄 포함) 붙여넣고 저장합니다. 폴더가 이미 있다고 나오면 무시합니다.

```text
-----BEGIN CERTIFICATE-----
(여기에 입력)
-----END CERTIFICATE-----
```

저장이 됐는지 확인합니다.

```bat
type C:\certs\presto.crt
```

## 3. 인증서를 presto.jks로 변환

DBeaver의 Presto 드라이버는 `.crt`를 바로 읽지 못해서 변환합니다.

```bat
del C:\certs\presto.jks
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto -file C:\certs\presto.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

- 첫 줄에서 파일을 찾을 수 없다고 나오면 무시합니다.
- `Certificate was added to keystore`가 나오면 성공입니다.
- `presto.jks`는 메모장으로 열지 마세요. 저장하면 손상됩니다.
- `지정된 경로를 찾을 수 없습니다`가 나오면 DBeaver가 다른 곳에 설치된 것입니다. `where /r "C:\Program Files" keytool.exe`로 찾아 명령의 경로를 바꿉니다.

## 4. 로그인 방식 확인, API 키 만들기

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

## 5. DBeaver 프록시 예외 등록

1. DBeaver 메뉴 **창(Window) → 환경설정(Preferences)**
2. **연결(Connections) → 네트워크 연결(Network Connections)**
3. **프록시 우회(Proxy bypass)** 에 추가

```text
(여기에 입력)
```

4. 적용 후 DBeaver 재시작

안 하면 연결 테스트는 성공해도 카탈로그를 펼치거나 쿼리할 때 `503 Service Unavailable`이 납니다.

## 6. DBeaver 연결

1. hosts를 바꿨다면 DBeaver 재시작
2. 새 연결 → **PrestoDB** → 연결 방식 **URL** 선택
   - **PrestoSQL**(또는 Presto)과 헷갈리지 마세요. PrestoSQL로 만들면 카탈로그 트리 없이 `call_center`, `catalog_page` 같은 샘플 테이블만 보입니다. 이미 만들었다면 PrestoDB로 새로 만듭니다.
3. URL 입력

```text
jdbc:presto://PRESTO주소:443?SSL=true&SSLTrustStorePath=C:/certs/presto.jks&SSLTrustStorePassword=changeit
```

4. 사용자 이름/비밀번호: 4번 표의 값
5. **드라이버 속성 탭의 SSL 항목은 비워 두기** (URL과 양쪽에 있으면 오류)
6. 연결 이름은 엔진을 알 수 있게 짓습니다 (예: `wxd-presto802`)

### 접속 확인

연결 테스트 성공만으로는 부족합니다. SQL 편집기에서 실행해 봅니다.

```sql
SHOW CATALOGS;
```

쓰려는 카탈로그(예: `iceberg`)가 목록에 없으면 그 엔진에 카탈로그가 연결되지 않은 것입니다.
