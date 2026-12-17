# DBeaver에서 Presto(watsonx.data) SSL 연결

`C:\ssl.crt`를 DBeaver가 읽을 수 있는 `presto.jks`로 변환해 연결하는 방법입니다.

> 이 저장소에는 실제 인증서, `.jks` 파일, 호스트명, 계정을 올리지 마세요.

## 1. 폴더 만들기, 기존 파일 삭제

명령 프롬프트(cmd)에서 실행합니다. PowerShell에서는 2번 명령이 그대로 동작하지 않습니다.

```bat
mkdir C:\certs
del C:\certs\presto.jks
```

폴더가 이미 있다거나 파일을 찾을 수 없다고 나오면 무시하고 넘어갑니다.

## 2. 인증서 변환

```bat
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -importcert -alias presto -file C:\ssl.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

"인증서가 키 저장소에 추가되었습니다"가 나오면 성공입니다.

`presto.jks`는 메모장으로 열면 글자가 깨져 보이는 게 정상입니다. 열어서 저장하면 손상되니 열지 마세요.

## 3. 등록 확인

```bat
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -list -v -keystore C:\certs\presto.jks -storepass changeit
```

소유자(Owner)에 Presto 호스트명이 보이는지 확인합니다.

## 4. DBeaver 드라이버 속성

연결 우클릭 → 연결 편집 → 드라이버 속성(Driver properties)

| 속성 | 값 |
|---|---|
| `SSL` | `true` |
| `SSLTrustStorePath` | `C:/certs/presto.jks` |
| `SSLTrustStorePassword` | `changeit` |

복사용:

```text
C:/certs/presto.jks
```

```text
changeit
```

호스트는 IP가 아니라 인증서에 적힌 호스트명을 넣고 Test Connection을 누릅니다.

## 5. 호스트를 찾을 수 없다고 나올 때 (`could not resolve host`, `unknown host`)

### 5-1. 주소의 IP와 프록시 확인

cmd에 그대로 붙여넣고 Enter를 누릅니다. `URL:`이 나오면 브라우저 주소창의 watsonx.data 콘솔 주소를 `https://`까지 전부 붙여넣습니다.

```bat
powershell -NoProfile -Command "$u=[uri](Read-Host 'URL').Trim(); 'HOST  : '+$u.Host; 'PROXY : '+[Net.WebRequest]::GetSystemWebProxy().GetProxy($u); 'IP    : '+([Net.Dns]::GetHostAddresses($u.Host) -join ', ')"
```

| 결과 | 다음 단계 |
|---|---|
| `IP`에 값이 나옴 | 5-2로 진행 |
| `IP`는 오류, `PROXY`가 입력한 주소와 다름 | 브라우저가 프록시로 접속 중. 담당자에게 IP 요청 |
| `IP`는 오류, `PROXY`가 입력한 주소와 같음 | 브라우저와 cmd가 같은 PC(또는 같은 VDI)에서 실행 중인지 확인 |

같은 명령에 Presto 주소를 넣으면 Presto 주소가 조회되는지도 확인할 수 있습니다.

### 5-2. hosts 파일에 Presto 주소 등록

같은 클러스터의 `apps` 주소는 보통 같은 IP를 씁니다. 메모장을 관리자 권한으로 실행해 `C:\Windows\System32\drivers\etc\hosts` 맨 아래에 추가합니다.

```text
콘솔의_IP    Presto호스트명
```

내 PC에만 적용되는 임시 방법입니다. 안 되면 추가한 줄을 지우고 담당자에게 DNS 등록을 요청합니다.

### 5-3. Presto 주소가 맞는지 확인

```bat
curl.exe -k https://Presto호스트명/v1/info
```

`nodeVersion`이 든 JSON이 나오면 정상입니다.

Presto 외부 주소는 OpenShift 콘솔의 네트워킹 → 경로에서 Presto 서비스의 "위치"에 있습니다. `.svc`로 끝나는 주소는 클러스터 내부용이라 PC에서 쓸 수 없습니다.

## 안 될 때

| 증상 | 조치 |
|---|---|
| `rejects tag type 45` | `SSLTrustStorePath`에 `.crt`를 넣은 것. `.jks` 경로로 변경 |
| `PKIX path building failed` | 아래 "CA 인증서 추가" 실행. 그래도 같으면 접속하는 Presto 호스트/포트의 인증서가 맞는지 확인 |
| `No subject alternative names`, `No name matching` | IP 대신 인증서에 적힌 호스트명으로 접속 |
| `keystore password was incorrect` | `SSLTrustStorePassword` 값 확인 |
| `401`, `Authentication failed` | SSL은 통과. 계정 확인 |
| `지정된 경로를 찾을 수 없습니다` | `where /r "%LOCALAPPDATA%" keytool.exe` 또는 `where /r "C:\Program Files" keytool.exe`로 위치를 찾아 경로 수정 |
| `ssl.crt`를 찾을 수 없음 | `dir C:\ssl*`로 실제 이름 확인 (`ssl.crt.txt`일 수 있음) |
| `alias <presto> already exists` | 아래 "처음부터 다시" 실행 |

### CA 인증서 추가

`ssl.crt`에 BEGIN/END 묶음이 2개 있어도 2번 명령은 첫 번째만 등록합니다.
두 번째 묶음을 `C:\certs\presto-ca.crt`로 따로 저장한 뒤 실행합니다.

```bat
"C:\Users\USER\AppData\Local\DBeaver\jre\bin\keytool.exe" -importcert -alias presto-ca -file C:\certs\presto-ca.crt -keystore C:\certs\presto.jks -storepass changeit -noprompt
```

### 처음부터 다시

```bat
del C:\certs\presto.jks
```

삭제 후 2번부터 다시 실행합니다. 서버 인증서가 갱신됐을 때도 새 `ssl.crt`로 똑같이 합니다.
