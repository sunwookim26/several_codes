# TODOS

DataStage 에 노드를 어떻게 놓고 설정하는지 정리했습니다.

## 전체 흐름

Pipeline 이 테이블 목록을 돌면서 적재 Job 을 부르고, 적재 Job 안의 Flow 가 원천을 읽어 저장합니다. 번호는 문서 번호입니다.

```mermaid
%%{init: {"flowchart": {"wrappingWidth": 400}}}%%
flowchart TB
  M["MetaTable<br/>(Run Bash script)<br/>대상 테이블 목록"]
  subgraph LOOP["Pipeline 의 Loop · 테이블마다 반복 (4 병렬 Loop · 5 원천별 동시 실행)"]
    direction LR
    T["테이블 정보 조회<br/>(Run Bash script)"]
    B["Branch<br/>(Run Bash script)<br/>6 분기"]
    J["적재 Job<br/>(Run DataStage job)"]
    T --> B --> J
  end
  subgraph JOB["DataStage Flow · 적재 Job 안"]
    direction LR
    S["원천 커넥터<br/>2 페이징 · 3 분할 읽기"]
    X["Transformer<br/>관리 컬럼 추가"]
    P["Presto<br/>Ingest · Append"]
    S --> X --> P
  end
  M --> LOOP
  LOOP -- "테이블마다 Job 실행" --> JOB

  classDef pipe fill:#E8F1FB,stroke:#4A78B5,color:#1a1a1a
  classDef ds fill:#E9F5EC,stroke:#4E9A5F,color:#1a1a1a
  classDef wxd fill:#FFF2E0,stroke:#D08A2E,color:#1a1a1a
  classDef opt fill:#FFF9DB,stroke:#C9A227,color:#1a1a1a
  class M,T,J pipe
  class B opt
  class S,X ds
  class P wxd
  style LOOP fill:#F7F8FA,stroke:#8A8F98,color:#1a1a1a
  style JOB fill:#F7F8FA,stroke:#8A8F98,color:#1a1a1a
```

[그림 파일 (PNG)](img/00_overall.png)

## 문서

| 구분 | 문서 | 내용 |
|---|---|---|
| 공통 | [0_기본구조.md](0_기본구조.md) | 기본 노드 흐름, 노드·링크 설정, 공통 규칙 |
| 준비 | [1_원천조사.md](1_원천조사.md) | 테이블별 PK · 인덱스 전수 조사 (MS SQL Server, DB2) |
| Flow (Job 안) | [2_페이징.md](2_페이징.md) | REST API 를 다음 페이지까지 이어서 호출 |
| Flow (Job 안) | [3_분할읽기.md](3_분할읽기.md) | 큰 테이블 하나를 나눠서 읽기 |
| Pipeline | [4_병렬Loop.md](4_병렬Loop.md) | 한 시스템의 테이블 여러 개를 동시에 |
| Pipeline | [5_원천별_동시_실행.md](5_원천별_동시_실행.md) | 여러 시스템을 동시에 |
| Pipeline | [6_분기.md](6_분기.md) | 테이블에 따라 다른 Job 실행 |

Bash 노드에 붙여 넣는 스크립트는 [scripts](scripts) 에 있습니다. 맨 위의 인증서 칸이 있으면 그것만 채웁니다.
