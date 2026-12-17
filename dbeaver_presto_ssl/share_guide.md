# DBeaver로 watsonx.data Presto 접속하기

업무 PC의 DBeaver에서 Presto 엔진에 접속하는 방법입니다. 순서대로 복사해 실행하면 됩니다.
명령은 모두 **명령 프롬프트(cmd)**에서 실행합니다.

## 1. hosts 파일 등록

Presto 주소는 사내 DNS에 없어서 PC에 직접 등록합니다.

1. 시작 메뉴에서 메모장 우클릭 → **관리자 권한으로 실행**
2. 파일 → 열기 → 아래 경로 입력 (파일 형식은 **모든 파일**)

```text
C:\Windows\System32\drivers\etc\hosts
```

맨 아래에 다음 두 줄을 추가하고 저장합니다. 이미 있는 줄은 빼고 추가하세요.

```text
IP입력    콘솔호스트입력
IP입력    Presto호스트입력
```

등록됐는지 확인합니다.

```bat
curl.exe -k https://Presto호스트입력/v1/info
```

`Unauthorized` 또는 JSON이 나오면 정상입니다.
`Could not resolve host`가 나오면 hosts 저장 여부와 오타를 확인하세요.

## 2. SSL 인증서 준비

`presto.jks` 파일을 전달받았다면 `C:\certs` 폴더를 만들어 넣고 3번으로 넘어갑니다. 없으면 아래 명령으로 만듭니다.

### 인증서 받기

```bat
mkdir C:\certs
```

```bat
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -printcert -rfc -sslserver Presto호스트입력:443 > C:\certs\presto.crt
```

### DBeaver용으로 변환

```bat
"%LOCALAPPDATA%\DBeaver\jre\bin\keytool.exe" -J-Duser.language=en -importcert -alias presto -file C:\certs\presto.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

`Certificate was added to keystore`가 나오면 성공입니다.
`presto.jks`는 메모장으로 열면 깨져 보이는 게 정상이니 열어서 저장하지 마세요.

경로를 찾을 수 없다고 나오면 아래 명령으로 `keytool.exe` 위치를 찾아 바꿔 넣습니다.

```bat
where /r "C:\Program Files" keytool.exe
```

## 3. 로그인 정보 준비

watsonx.data에 로그인하는 방식에 따라 DBeaver에 넣는 값이 다릅니다.

| 로그인 방식 | DBeaver 사용자 이름 | DBeaver 비밀번호 |
|---|---|---|
| IBM 로그인 | 콘솔 사용자 이름 | 콘솔 비밀번호 |
| OpenShift 로그인 | `ibmlhapikey_사용자이름` | API 키 |

### API 키 만들기 (OpenShift 로그인만)

1. 아래 주소를 **본인 계정**으로 엽니다.

   ```text
   https://콘솔호스트입력/zen/
   ```

2. 오른쪽 위 사람 아이콘 → 프로필 및 설정 → API 키 → 새 키 생성 → 생성 → 복사
3. 같은 화면에서 **사용자 이름**을 확인합니다.

- 키는 만들 때만 볼 수 있고, 새로 만들면 기존 키는 못 쓰게 됩니다.
- API 키는 비밀번호와 같으니 다른 사람과 공유하지 마세요.

## 4. DBeaver 연결

1. DBeaver를 재시작합니다.
2. 새 연결 → **PrestoDB** → 연결 방식 **URL** 선택
3. 아래 URL을 붙여넣습니다.

   ```text
   jdbc:presto://Presto호스트입력:443?SSL=true&SSLTrustStorePath=C:/certs/presto.jks&SSLTrustStorePassword=changeit
   ```

4. 사용자 이름과 비밀번호에 3번에서 준비한 값을 넣습니다. `ibmlhapikey_`는 전부 소문자이고 `ibm` 다음은 소문자 L입니다.
5. 드라이버 속성 탭의 SSL 항목은 비워 둡니다.

SQL 편집기에서 아래 쿼리가 실행되면 접속된 것입니다. 연결 테스트 성공만으로는 확인되지 않습니다.

```sql
SHOW CATALOGS;
```

## 오류가 날 때

| 오류 | 조치 |
|---|---|
| `UnknownHost`, `could not resolve host` | 1번 hosts 등록 확인 후 DBeaver 재시작 |
| `cannot get token` | OpenShift 로그인 계정에 비밀번호를 넣은 경우. 3번의 API 키를 사용하고 사용자 이름의 대소문자 확인 |
| `Unauthorized`, `401` | 사용자 이름과 비밀번호 다시 입력 |
| `PKIX path building failed` | `C:\certs\presto.jks`를 지우고 2번 다시 실행 |
| `both in argument and url` | 드라이버 속성 탭의 SSL 항목을 지우거나 새 연결로 만들기 |
| `Access Denied: Cannot ...` | 접속은 성공. 카탈로그나 테이블 권한을 담당자에게 요청 |
