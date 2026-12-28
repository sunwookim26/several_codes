# datastage_test

DataStage 와 Orchestration Pipeline 에서 Veeva Vault API **v23.3** 을 호출해 RAW 까지 적재한 방법입니다. API 설명은 [api_knowledge.md](../api_knowledge.md) 에 있습니다.

| 순서 | 문서 | 하는 일 | 쓰는 API |
|---|---|---|---|
| 1 | [01_객체목록_조회.md](01_객체목록_조회.md) | 객체 목록 조회. API 응답을 저장해서 보는 방법 | `GET /metadata/vobjects` |
| 2 | [02_객체메타_DDL생성.md](02_객체메타_DDL생성.md) | 객체의 필드를 조회해 RAW DDL 만들기 | `GET /metadata/vobjects/{객체}` |
| 3 | [03_VQL_적재_파이프라인.md](03_VQL_적재_파이프라인.md) | VQL 로 데이터를 받아 RAW 에 적재 | `POST /query` |
| 4 | [04_VQL_페이징.md](04_VQL_페이징.md) | 다음 페이지가 없을 때까지 이어서 받기 | `POST` `next_page` |

## 전체 흐름

```
Veeva_Auth  →  MetaTable  →  Loop in sequence (객체마다)
                               └ VQL_Info  →  Run DataStage job  →  Expand
                                                  │
                                                  └ REST_KeepAlive → REST_Query (페이지 반복) → Presto
```

## 스크립트

모두 Run Bash script 노드에 붙여 넣습니다. 맨 위에 인증서 칸이 있으면 그것만 채웁니다.

| 파일 | 노드 | 하는 일 |
|---|---|---|
| [veeva_auth.sh](scripts/veeva_auth.sh) | Veeva_Auth | 로그인 한 번 하고 `sid` 를 넘김 |
| [metatable.sh](scripts/metatable.sh) | MetaTable | 대상 객체 목록과 기준일을 넘김 |
| [vql_info.sh](scripts/vql_info.sh) | VQL_Info | 객체 하나의 VQL 을 메타에서 읽음 |
| [expand.sh](scripts/expand.sh) | Expand | 저장한 응답을 펼쳐 RAW 테이블에 넣음 |

연결만 먼저 확인하고 싶을 때는 [참고용 script 의 veeva_auth.sh](<../참고용 script/veeva_auth.sh>) 를 씁니다. 네트워크 연결부터 차례로 확인합니다.
