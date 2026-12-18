# DataStage · Orchestration Pipeline 개발 구조 가이드

원천 16개 시스템을 watsonx.data Iceberg RAW(`raw_struct`)로 수집할 때 **원천 연결 → 파이프라인 → Job → ETL(Flow)** 을 어떤 구조로, 어떤 순서로 만들지 정리한 문서입니다.

기존에 설계된 구조(설계 문서: RAW_존_설계도, RAW_반복실행_예시, RAW_BRONZE_설계_FAQ, PoC_점검표, 설계_구현가능성_검증, DataStage_Job_개념도)를 기준으로 하고, 현장에서 직접 확인한 결과와 지금 개발 범위(LIMS2 데모 → 원천 확대)에 맞춰 바꿔야 할 점을 더했습니다.

> - 복사해서 쓰는 Bash 스크립트·SQL: [`복사용_코드.md`](복사용_코드.md)
> - 그림으로 보는 구조 (전체 구조, 파이프라인 계층, 메타 조회 흐름, ETL 내부 등): [`구조도.md`](구조도.md)
> - 기준 버전: IBM Software Hub 5.4 (DataStage Next Gen, Orchestration Pipelines), watsonx.data 2.4 Presto(Java) + Iceberg (기존 설계 문서 기준). 화면 이름은 버전마다 조금 다를 수 있습니다.
> - 표시: **[문서]** IBM 문서로 확인 · **[현장]** 현장에서 직접 해 보고 확인 · **[확인 필요]** PoC·관리자 확인 · **[제안]** 이 문서의 권장안
> - Job 파라미터 확정과 공통 파이프라인은 담당 범위가 아니므로 그 부분은 **데모용 / 제안** 으로만 적었습니다.

## 목차

- [0. 결론 한 장](#0-결론-한-장)
- [1. 지금 상황](#1-지금-상황)
- [2. DataStage · Pipeline 핵심만](#2-datastage--pipeline-핵심만)
- [3. 원천 연결 (먼저 할 일)](#3-원천-연결-먼저-할-일)
- [4. 파이프라인 구조](#4-파이프라인-구조)
- [5. Job 구조](#5-job-구조)
- [6. ETL (Flow) 설계](#6-etl-flow-설계)
- [7. 기존 설계와 현장 결과가 다른 곳](#7-기존-설계와-현장-결과가-다른-곳)
- [8. 리스크 Top 10](#8-리스크-top-10)
- [9. 진행 순서 체크리스트](#9-진행-순서-체크리스트)
- [10. 누구에게 무엇을 확인할지](#10-누구에게-무엇을-확인할지)
- [11. 참고 문서](#11-참고-문서)

---

## 0. 결론 한 장

1. **큰 구조는 기존에 설계된 구조 그대로 간다.** 마스터 → RAW 파이프라인 → 원천 1개 처리(하위 파이프라인) → 테이블 Loop → DB 유형별 **범용 Job(RCP)** → Ingest 적재. Run 1건 = 테이블 1개.
2. **현장에서 확인한 세 가지 때문에 설계 그대로는 안 되는 곳이 있다.**
   - Bash 노드에 `psql`·`python` 이 없다 [현장] → psql 반입(관리자 작업) 전까지 메타 조회는 **curl 로 Presto REST API 호출**로 대신한다 ([복사용 코드 2](복사용_코드.md#2-메타-조회--loop-목록-presto-rest)).
   - Ingest 는 **컬럼 위치로 맞춘다**(자리를 바꾸면 오류) [현장] → 조회 컬럼 순서 = RAW DDL 순서를 규칙으로 고정한다. 관리 컬럼 위치(지금 DDL 맨 앞)와 DDL 생성기(`type_converting` 은 맨 뒤)를 하나로 맞춰야 한다.
   - 메타·실행 기록이 임시로 Iceberg 에 있다 → Iceberg 는 동시 쓰기를 지원하지 않으므로 **병렬 Loop 안에서 같은 Iceberg 테이블에 기록하지 않는다**.
3. **원천 연결은 DB 유형별로 1개씩 먼저 뚫고 나머지는 복제한다.** 순서: MS SQL(8개 시스템·연결 약 10개, LIMS2 성공) → Oracle(SHE·SRM, 5.4 문서 지원 버전 밖이라 먼저 테스트) → Db2(EAM) → MySQL(LAS) → SaaS(EQUIS=Veeva, SFDC — 폐쇄망이면 인터넷 경로가 먼저) → SAP RFC(ERP·MDM, 담당 확인).
4. **Job 은 DB 유형별 범용 Flow 1개**를 기본으로 하고(전체·증분은 `where_cond` 로 구분), 조회 모양이 다른 것(Change Tracking, Veeva, SFDC, SAP, 암호화 대상)만 따로 만든다.
5. **지금 할 일**: LIMS2 데모 파이프라인 완성 → 데모로 PoC P1~P4 결과 기록 → MS SQL 나머지 연결 → Oracle·Db2·MySQL 연결 테스트 → SaaS·SAP 경로 협의. ([9장 체크리스트](#9-진행-순서-체크리스트))

---

## 1. 지금 상황

| 항목 | 현재 | 비고 |
|---|---|---|
| 플랫폼 | Software Hub 5.4 · DataStage Next Gen · Orchestration Pipelines · watsonx.data(Presto Java + Iceberg) | 기존 설계 문서 기준 |
| 타겟 이름 | `raw_struct.{원천코드 소문자}.{원천 테이블 소문자}` (예: `raw_struct.lims2.country`) | LIMS 는 `lims1` / `lims2` |
| 관리 컬럼 | `btch_id`, `base_dt`, `ld_dtm`, `src_sys_cd` — 지금 DDL 은 **맨 앞** | `type_converting` 생성기는 맨 뒤 → [7장](#7-기존-설계와-현장-결과가-다른-곳) |
| 적재 | base_dt 단위 삭제 후 재적재, 전부 증분 수집 | |
| 쓰기 모드 | **Ingest** | Insert 는 1분 80건 수준이라 불가 [현장] |
| 데모 | LIMS2(MS SQL 2017, 운영 서버) 연결 성공, 조회 500건 제한, 소량 테이블 | |
| 데모 메타 | `raw_struct.temp.temp_tbl_meta` (임시 Iceberg) → 나중에 포털 k8s RDB | 원천 스키마·테이블은 컬럼을 나눠 저장 |
| 데모 파라미터 | `base_dt`, `tgt_tbl`, `tgt_schema`, `where_cond` (+ 원천 `스키마.테이블`) | 확정은 담당 아님 |
| Bash 노드 도구 | `curl`, `jq`, `cpdctl` 있음 / `python3`, `python`, `java`, `psql` 없음 [현장] | |
| 담당 범위 | 원천 연결·RAW 수집 개발. 공통 파이프라인·Job 파라미터 확정은 아님 | |

### 원천 시스템 (16개)

| 코드 | 솔루션 | 원천 DB | 연결 방식(예정) |
|---|---|---|---|
| LIMS (lims1/lims2) | STARLIMS | MS SQL 2017 | DB 직접 |
| MES | Syncade | MS SQL 2012, 2019 | DB 직접 (인스턴스 2개) |
| MX | Manufacturing Excellence | MS SQL 2019 Enterprise | DB 직접 |
| SCP | In house | MS SQL 2019 Standard | DB 직접 |
| CAMS | IdentityIQ | MS SQL 2019 | DB 직접 |
| BCMS | (없음) | MS SQL 2019 | DB 직접 |
| BSCM | AUD Platform | MS SQL 2017 | DB 직접 |
| CRMS | (없음) | MS SQL 2019 | DB 직접 |
| SHE | Nexacro | Oracle 11.2.0.4 | DB 직접 |
| SRM | emro SMARTsuite 9.1 | Oracle 12.2.0.1 | DB 직접 |
| EAM | IBM Maximo | IBM Db2 11.1 | DB 직접 |
| LAS | Law.ai | MySQL 8.4 | DB 직접 (메타가 SQL Server 타입이라 실제 원천 확인 필요) |
| EQUIS | Veeva | Veeva Vault (SaaS) | REST API (VQL, Direct Data API 불가) |
| SFDC | Salesforce | Salesforce (SaaS) | API |
| ERP | SAP ECC 6.0 EhP4 | Oracle 10.2.0.5 | **SAP RFC** |
| MDM | SAP MDG 7.0 | Oracle 11.2.0.4 | **SAP RFC** |

---

## 2. DataStage · Pipeline 핵심만

자세한 설명은 기존 설계 문서 `DataStage_Job_개념도`, `DataStage_Pipeline_Flow_매뉴얼` 에 있으니 개발할 때 꼭 알아야 하는 것만 적습니다.

### 2.1 자산과 실행 단위

| 자산 | 무엇인가 | 개발 포인트 |
|---|---|---|
| Connection | 원천·타겟 접속 정보 | 원천 인스턴스마다 1개. Flow 는 Connection 을 고르기만 함 |
| Flow | Stage·Link 로 그린 처리 설계. 파라미터는 `#이름#` 자리만 | 컬럼 정의 없이 RCP 로 만든 **범용 Flow** 가 핵심 |
| Compile | Flow → 실행 코드. **Job 자산은 안 생김** | Flow 를 고치면 다시 Compile 후 파이프라인 실행 |
| Job | Flow 1개 + 실행 환경 + 파라미터 기본값 + Parameter Set | Flow 1 : Job N 가능 (예: 같은 Flow 로 full/incr Job 2개) |
| Job Run | Job 을 한 번 실행한 기록 (값·상태·로그·건수) | 모든 Job 은 기본 **멀티 인스턴스** → 같은 Job 을 값만 바꿔 동시에 실행 가능. 같은 테이블 동시 쓰기 방지는 개발자 몫 |
| Parameter Set | 파라미터 묶음 (값 세트로 개발/운영 전환) | 접속 이름·카탈로그 같은 환경 값 |
| Pipeline | 노드·링크·Loop 로 실행 순서를 조율 (데이터 처리 안 함) | 옛 Sequence Job 대체 |
| Pipelines job | Pipeline 1개 + 스케줄 | 다른 파이프라인에서 부르려면(Run Pipelines job 노드) 이게 있어야 함 |

### 2.2 우리가 쓰는 파이프라인 노드

| 노드 | 용도 |
|---|---|
| Run Bash script | 메타 조회 → Loop 목록 만들기, 결과 확인, cpdctl 호출 |
| Loop in parallel / Loop in sequence | 테이블·원천 반복. 병렬은 Parallelism(최대 동시 수) 지정 |
| Run DataStage job | Job 1개 실행 (반복마다 Run 1건). **Flow 가 아니라 Job 을 고름** |
| Run Pipelines job | 하위 파이프라인(원천 1개 처리) 호출 |
| Set user variables | base_dt, btch_id 같은 값 계산 |
| Terminate pipeline / Terminate loop, Exception handler, Send email | 오류 처리·알림 |

"Run SQL" 같은 SQL 전용 노드는 없습니다. SQL 은 Bash(클라이언트·curl) 또는 Flow 안 watsonx.data 커넥터(Static statement, Before/After SQL)로 실행합니다 (기존 설계 검증 문서 §1).

### 2.3 꼭 알아야 할 한도·제약

| 항목 | 내용 | 근거 |
|---|---|---|
| Job 파라미터·User variable 크기 | **이름 포함 2K 이하** | [문서] 5.4 Pipelines known issues |
| Bash 출력 변수 | 문자열은 1KB 넘으면 경고, 2KB 이상 오류. **List 출력은 커도 됨** | [문서] Configuring pipeline nodes |
| Bash 출력 쓰는 법 | 출력 변수 `xxx` 의 값은 `${xxx_PATH}` 가 가리키는 파일에 씀 | [문서] |
| Bash 금지 옵션 | `ls`, `-l`, `-la`, `-lrt` 같은 옵션을 쓰면 보안 검사에 걸려 검증 오류 | [문서] Limitations |
| 암호화 값 | 암호화 파라미터는 Run Bash script / Run DataStage job / Run Pipelines job 에서만 복호화. 암호화 환경 변수는 임시 **파일로 마운트**됨 | [문서] |
| 환경 변수·로그 | 환경 변수 128KB 이하, 로그 4MB 넘으면 잘림, 파이프라인 실행 72시간 넘으면 실패 | [문서] |
| 노드 수 | 활성 파이프라인 전체 Small 6,000 / Medium 9,000 / Large 12,000 (반복 횟수 × 반복 안 노드 수로 셈) [문서]. 파이프라인 1개는 1,200 노드 이하 권고 (기존 설계 검증 문서) | [문서] + 기존 설계 검증 |
| 깊은 중첩 Loop | 이벤트 상세(링크·반복 횟수)가 안 보일 수 있음 | [문서] |
| Iceberg 동시 쓰기 | 지원 안 함 → 같은 테이블은 순차, 다른 테이블끼리 병렬 | [문서] |
| Ingest | Presto 를 거치지 않고 스토리지에 직접 쓰고 MDS 에 등록. Reject 링크 없음. Append 는 **테이블이 없으면 새로 만듦** | [문서] + 기존 설계 검증 |
| Before SQL DELETE + Ingest | 커밋 2번 (원자적이지 않음, 재실행은 멱등) | 기존 설계 검증 |
| RCP | 컬럼별 변환 불가, ELT 모드 불가. LOB 있으면 Array size = 1 필요 | [문서] + 기존 설계 검증 |
| Ingest 직후 조회 | Presto 메타스토어 캐시(기본 2분 갱신) 때문에 방금 적재한 행이 바로 안 보일 수 있음 (5.1.1 known issue) | [문서] → 5.4 [확인 필요] |

### 2.4 동시 실행은 4층에서 정해진다

`파이프라인 Loop 의 Parallelism` → `Job 멀티 인스턴스` → `PX 런타임(WLM 대기열·Pod)` → `Job 안 분할 읽기(파티션)`.
실제로 동시 실행 수를 정하는 값은 **Loop 의 Parallelism** 입니다. WLM 의 동시 Job 수는 파이프라인에서 실행한 Job 을 세지 않습니다 (기존 설계 `RAW_반복실행_예시` §6).
원천 DB 세션 수 = 동시 Run 수 × 각 Run 의 분할 수 → 운영 원천(LIMS2 등)은 이 값으로 DBA 와 상한을 합의합니다.

---

## 3. 원천 연결 (먼저 할 일)

### 3.1 원칙 [제안]

| 원칙 | 내용 |
|---|---|
| Connection 단위 | **원천 DB 인스턴스마다 1개**. LIMS1·LIMS2 따로, MES 2012·2019 따로 |
| 이름 | `cn_{시스템 소문자}` (예: `cn_lims2`, `cn_mes2012`, `cn_she`), 타겟 `cn_wxd_raw`, 메타 `cn_meta` |
| 커넥터 선택 | "for DataStage" 연결이 있으면 우선 (Oracle Database for DataStage, IBM Db2 for DataStage) — 분할 읽기·Before/After SQL·Reject 지원. MS SQL 은 일반 커넥터 (Reject·Sparse lookup 없음, 분할 읽기 문서 없음) |
| 계정 | 읽기 전용 + 딕셔너리 조회 권한(컬럼 목록 생성용). 개인 계정이 아니라 **배치용 공용 계정**으로 받기 (스케줄·다른 사람 실행 시 문제 예방) |
| 환경 전환 | 개발/운영 값은 Parameter Set 으로. 5.4 는 연결 속성 화면에서 바로 Parameter Set 을 만들 수 있음(기존 설계 매뉴얼 3.6). 연결 자산 자체를 파라미터로 바꾸는 것은 PoC A9 |
| 네트워크 | **DataStage 런타임 Pod → 원천 IP:Port** 방화벽이 열려야 함. 업무 PC 에서 되는 것과 별개. 원천 방화벽에 등록할 클러스터 출발 IP(egress)를 인프라 담당에게 받기 |
| 부하 | 운영 원천은 동시 세션 상한·수집 허용 시간대·격리 수준(NOLOCK/UR 허용 여부)을 DBA 와 합의 |

### 3.2 시스템별 연결 매트릭스

| 시스템 | 원천 | 권장 연결 유형 | 문서상 지원 버전 | 먼저 확인할 것 |
|---|---|---|---|---|
| LIMS1, LIMS2 | MS SQL 2017 | Microsoft SQL Server | 4.7 문서 기준 SQL Server 2000+ (5.4 재확인) | LIMS2 성공 [현장]. LIMS1 은 같은 방식 |
| MES | MS SQL **2012**, 2019 | Microsoft SQL Server | 위와 같음 | **2012 는 TLS 1.2 지원 여부** (3.3) |
| MX, SCP, CAMS, BCMS, CRMS | MS SQL 2019 | Microsoft SQL Server | 위와 같음 | CAMS(IdentityIQ)는 개인정보 → 암호화 대상 컬럼 여부 |
| BSCM | MS SQL 2017 | Microsoft SQL Server | 위와 같음 | |
| SHE | Oracle 11.2.0.4 | Oracle Database for DataStage (안 되면 Generic JDBC) | 5.4 Oracle 연결 문서는 **19c·21c 만** 명시 | **연결 테스트 최우선** (3.3) |
| SRM | Oracle 12.2.0.1 | 위와 같음 | 위와 같음 | 위와 같음 |
| EAM | Db2 11.1 (Maximo) | IBM Db2 for DataStage (또는 IBM Db2) | 4.8 문서 기준 Db2 11.1·11.5 | Db2 for DataStage 는 **관리자 라이선스 인증서 설정** 필요 |
| LAS | MySQL 8.4 | MySQL (안 되면 Generic JDBC) | 4.7 문서 기준 Enterprise 5.0+, **Community 는 5.7 까지** | 에디션 확인, 메타가 SQL Server 타입인 이유 확인 |
| SFDC | Salesforce | Salesforce API for DataStage | 문서상 최신 지원 API 61.0 | **클러스터 → 인터넷 경로** |
| EQUIS | Veeva Vault | 전용 커넥터 없음 → 3.4 | - | **클러스터 → 인터넷 경로**, 수집 방식 결정 |
| ERP, MDM | SAP (RFC) | SAP Bulk Extract / SAP Delta Extract | - | 담당자·SAP NW RFC SDK·RFC 권한 (3.3) |

> 기존 설계 자료의 `offline-bundle/jdbc/` 에 `mssql-jdbc`, `mysql-connector-j`, `postgresql` 드라이버가 준비돼 있습니다. 전용 연결이 안 될 때 Generic JDBC 대안으로 씁니다 (Oracle 드라이버는 없음 → 필요 시 반입).

### 3.3 DB 유형별 주의사항

#### MS SQL (8개 시스템, 연결 약 10개)

- **SQL Server 2012 (MES)**: 최신 Java·JDBC 드라이버는 TLS 1.2 이상만 쓰고 TLS 1.0/1.1 을 막습니다. 2012·2014 가 TLS 1.2 패치 전이면 `The driver could not establish a secure connection to SQL Server by using SSL encryption` 오류가 납니다 → 원천 서버의 TLS 1.2 지원(서비스팩·업데이트, Windows Schannel 설정)을 DBA 에게 확인. 클라이언트에서 TLS 1.0 을 다시 켜는 것은 보안 정책상 권하지 않습니다.
- **명명된 인스턴스**: SQL Browser(UDP 1434)가 막혀 있는 경우가 많으니 인스턴스 이름 대신 **포트 번호**로 연결.
- **인증**: Windows 인증은 NTLM 외에는 안 됩니다 → SQL 인증 계정 또는 NTLM 도메인 계정.
- **날짜 리터럴**: `datetime` 에 `'2026-12-17'` 은 언어 설정(DATEFORMAT)에 따라 해석이 달라질 수 있음 → `'20261217'`(YYYYMMDD) 형식을 씁니다.
- **타입**: `datetime2(7)` → Iceberg 는 6자리(마이크로초)라 조용히 잘릴 수 있음, `uniqueidentifier`·`money`·`xml`·`sql_variant` 는 조회 SQL 에서 CAST (6.3).
- **한글**: `varchar` + Korean_Wansung 콜레이션 컬럼은 첫 적재 후 한글 값 몇 건을 원천과 대조.
- **분할 읽기**: MS SQL 커넥터는 문서화된 분할 읽기가 없습니다 (PoC A2). 큰 테이블은 단일 스트림 시간을 먼저 재 봅니다.

#### Oracle (SHE 11.2.0.4, SRM 12.2.0.1)

- **버전 지원**: 5.4 의 Oracle 연결 문서는 19c·21c 만 적혀 있습니다. Oracle 쪽 호환표로는 JDBC 19c 드라이버가 DB 11.2.0.4 까지 인증돼 있어 접속 자체는 될 가능성이 높지만, IBM 지원 범위 밖이므로 **가장 먼저 Test connection + 조회 테스트**를 하고, 결과를 설계 담당자와 공유합니다. 안 되면 Generic JDBC + `ojdbc8`(19c) 대안.
- ERP(10.2.0.5)는 최신 JDBC 드라이버 인증 범위 밖이지만 RFC 로 가므로 해당 없음.
- **접속 정보**: 11g 는 SID 로만 열려 있는 경우가 많음 → 서비스 이름/SID 구분해서 받기.
- **문자셋**: `NLS_CHARACTERSET`(KO16MSWIN949 / AL32UTF8) 확인, 한글 대조.
- **타입**: `DATE` 는 시각 포함 → timestamp. 정밀도 없는 `NUMBER` 는 `NUMBER(38,10)` CAST(DDL 과 같은 규칙), `CHAR` 뒤 공백, `CLOB` 은 RCP 와 함께 쓸 때 Array size = 1 필요.
- **분할 읽기**: Oracle Database for DataStage 의 Rowid range(기본, `DBA_EXTENTS` 권한 필요), Modulus·Min/Max 는 `NUMBER(p,0)` 키만.

#### Db2 11.1 (EAM · Maximo)

- IBM Db2 for DataStage 연결은 관리자가 **라이선스 인증서 파일**을 설정해야 만들 수 있습니다 → 안 돼 있으면 IBM Db2 연결로 먼저 테스트.
- Maximo 테이블에는 `ROWSTAMP` 컬럼이 있습니다. 날짜가 아니라 시퀀스 번호지만 행이 바뀌면 값이 바뀌어 **증분 키 후보**입니다 (워터마크 방식이라 실행 기록에 마지막 값 보관 필요). `CHANGEDATE` 가 있는 테이블은 날짜 구간도 가능.
- Maximo 타입(ALN, UPPER, YORN …)은 DB 에서 VARCHAR, SMALLINT 등으로 저장됨 → 조회 SQL 은 Db2 물리 타입 기준으로 CAST (6.3).

#### MySQL 8.4 (LAS)

- MySQL 연결 문서(4.7 기준)는 Community Edition 을 5.7 까지만 적고 있습니다 → 에디션이 Community 면 **Generic JDBC + Connector/J** 를 같이 준비.
- Generic JDBC 로 갈 때 URL 속성 후보: `useCursorFetch=true`(대용량 스트리밍), `zeroDateTimeBehavior=CONVERT_TO_NULL`(`0000-00-00` 날짜 오류 방지), `tinyInt1isBit=false`(tinyint(1) 이 boolean 으로 바뀌는 것 방지), 시간대 속성.
- LAS 메타가 SQL Server 타입(`datetime2`, `nvarchar` …)으로 와 있음 → 실제로 붙을 원천이 MySQL 인지, 중간 SQL Server 사본인지 먼저 확인.

#### Salesforce (SFDC)

- Salesforce API for DataStage 커넥터 사용. 대량은 Bulk API, 증분은 `SystemModstamp`(또는 `LastModifiedDate`), 삭제는 `IsDeleted`·queryAll 로 별도 처리.
- SaaS 라서 **클러스터에서 인터넷(프록시) 경로**가 먼저 열려야 합니다. 기존 설계 문서상 환경이 Airgap 이므로 가장 먼저 인프라 담당에게 확인.

#### SAP (ERP, MDM — RFC)

- DataStage 의 SAP Bulk Extract(테이블 대량 추출, RFC 기반 ABAP 추출), SAP Delta Extract(ODP 증분) 커넥터 대상.
- 필요한 것: SAP NW RFC SDK 라이브러리 반입(Airgap), RFC 사용자·권한(S_RFC 등), 추출용 ABAP 배포 승인(SAP Basis), 커넥터 라이선스 포함 여부.
- RCP 범용 Flow 와 모양이 달라 **SAP 전용 Flow** 가 필요합니다. 담당이 정해지기 전까지는 연결 정보·권한 요청만 먼저 진행.

### 3.4 Veeva Vault (EQUIS) 수집 경로

5.4 온프렘 팔레트에는 SaaS 에 있는 REST 스테이지가 없고(기존 설계 매뉴얼 4.22), Bash 노드에는 python 이 없어서 기존 [`veeva_vault_api`](../veeva_vault_api) 부록 C 의 "Bash 노드에서 Python" 방법은 그대로는 못 씁니다.

| 안 | 방법 | 장점 | 단점 |
|---|---|---|---|
| A | **Bash(curl + jq)** 로 VQL 조회, `next_page` 따라가며 JSON/CSV 파일 저장 → DataStage Flow 가 파일 읽어 Ingest | 대량·페이징·burst 한도 대기 처리 가능, 지금 런타임 도구만으로 가능 | Bash 노드와 DataStage 가 같이 볼 수 있는 저장 위치 필요 [확인 필요] |
| B | Hierarchical Data stage 의 REST step | DataStage 안에서 끝남 | `next_page` 반복 처리가 어려움 → 소량 객체만 |
| C | 지금 ADF 가 적재해 둔 Azure SQL 사본을 MS SQL 범용 Job 으로 수집 (전환 기간 임시) | 바로 가능, 메타도 이미 그 기준 | 원천이 아님, ADF 가 계속 돌아야 함, Azure 쪽 네트워크 필요 |
| D | 초기 대량분은 Vault 관리자 Scheduled Data Export 파일로 받기 | 천만 건 초기 적재에 유리 | 고객사 Vault 관리자 작업 필요 |

[제안] 네트워크 경로 확인 → **소량 객체로 A 를 PoC** (인증 → VQL 1페이지 → 파일 → Ingest) → 대량 초기분은 D 협의. C 는 데모·검증용으로만.

### 3.5 연결 테스트 순서 (원천마다 같은 순서)

1. Connection 만들기 → **Test connection**
2. Flow 에서 원천 커넥터 미리보기로 **확인용 SQL** 실행 (버전·현재 시각·한글 컬럼) — [복사용 코드 7](복사용_코드.md#7-원천-연결-확인용-sql)
3. 테스트 테이블 1개로 **1행 → 500행 Run** (운영 원천은 건수 제한 유지)
4. Presto 에서 **값 대조**: 건수, 소수 자릿수, 날짜·시각(9시간 밀림 여부), 한글, 앞뒤 공백
5. 결과를 연결 현황표에 기록 (버전, 연결 유형, 계정, 이슈)

### 3.6 원천 담당자에게 받을 것

| 항목 | 예 / 메모 |
|---|---|
| 호스트·포트 | IP 또는 DNS, 포트 (명명된 인스턴스도 포트로) |
| DB 이름 / 서비스 이름 / SID | Oracle 은 서비스 이름인지 SID 인지 |
| 버전·에디션 | MySQL Community/Enterprise, SQL Server 패치 수준(TLS 1.2) |
| 계정·인증 방식 | 읽기 전용 배치 계정, SQL 인증/NTLM |
| 대상 스키마·테이블 목록, 건수 | 대용량 테이블 표시 |
| 변경 식별 컬럼 | 수정일시 컬럼, Change Tracking 사용 여부, Maximo ROWSTAMP |
| 허용 시간대·동시 세션 상한 | 운영 서버 부하 기준 |
| 격리 수준 | NOLOCK / READ UNCOMMITTED / WITH UR 허용 여부 |
| 문자셋·콜레이션·시간대 | 한글, 서버 시간대 |
| TLS·인증서 | 암호화 연결 필수 여부, 인증서 |
| 방화벽 | 클러스터 출발 IP 등록 요청 |

---

## 4. 파이프라인 구조

### 4.1 전체 계층 (기존 설계)

```
seq_master_daily (마스터, 운영 스케줄은 이 Pipelines job 에만)
 ├─ base_dt, btch_id 결정
 ├─ Run Pipelines job : seq_raw_daily (RAW 계층)
 │    ├─ Run Bash script : 원천 목록 조회 (우선순위·동시 상한)
 │    └─ Loop in sequence (우선순위) ⊃ Loop in parallel (같은 순위 원천)
 │          └─ Run Pipelines job : seq_raw_src (원천 1개 처리, src_sys_cd 만 바꿔 재사용)  ◀ 지금 만들 것
 │                ├─ Run Bash script  : 테이블 목록 조회 (메타 → JSON 목록)
 │                ├─ Loop in parallel  : Parallelism = 원천 동시 상한
 │                │     └─ Run DataStage job : src2raw_{db} (테이블 1개 = Run 1건)
 │                └─ Run Bash script  : 결과 확인 (건수·실패 목록)
 ├─ QG1 원천 대비 건수 (불통과 시 알림 후 BRONZE 중단)
 └─ Run Pipelines job : seq_brz_* (BRONZE)
```

- 파이프라인 1개에 노드가 몰리지 않게 **원천 단위 하위 파이프라인**으로 나눕니다 (노드 수 한도, 원천별 실행 이력 구분).
- 공통 계층(마스터·RAW 계층·QG)은 공통 담당 영역이고, **원천 1개 처리 파이프라인(`seq_raw_src`)과 범용 Job** 이 지금 만들 부분입니다. LIMS2 데모를 이 모양으로 만들어 두면 그대로 하위 파이프라인이 됩니다.

### 4.2 지금 만들 것: 원천 1개 처리 파이프라인 (LIMS2 데모) [제안]

파이프라인 파라미터: `base_dt`(YYYY-MM-DD), `src_sys_cd`(예: `LIMS2`), `btch_id`

| 순서 | 노드 | 설정 |
|---|---|---|
| 1 | Run Bash script `get_tbl_list` | 스크립트: [복사용 코드 2](복사용_코드.md#2-메타-조회--loop-목록-presto-rest). 환경 변수: `PRESTO_URL`, `PRESTO_USER`, `PRESTO_PASSWORD`(암호화), `SRC_SYS_CD`←파라미터, `BASE_DT`←파라미터. 출력 변수 `tbl_list` (**List**) |
| 2 | Loop in parallel `loop_tbl` | List input ← `get_tbl_list` 의 `tbl_list`. Parallelism = **2** (운영 원천이므로 작게 시작) |
| 2-1 | └ Run DataStage job `run_src2raw` | Job: `src2raw_mssql`. 파라미터: 항목의 `src_tbl`·`src_cols`·`where_cond`·`tgt_schema`·`tgt_tbl`, 파이프라인의 `base_dt`·`btch_id`·`src_sys_cd`, `DSJobInvocationId` ← 항목의 `run_name`. 오류 정책: **Continue pipeline on error** |
| 3 | Run Bash script `check_result` | Loop 뒤. Presto 로 테이블별 base_dt 건수 출력 ([복사용 코드 3](복사용_코드.md#3-적재-결과-건수-확인-loop-뒤)) |

- 반복 1회 안 노드를 **1개**로 두면 노드 수 한도에 여유가 생깁니다 (시작·성공·실패 기록 노드는 PostgreSQL + psql 이 생긴 뒤에 추가).
- Loop 항목이 JSON 객체면 키가 출력 이름으로 풀립니다 [문서] → Run DataStage job 노드의 각 파라미터에서 "다른 노드에서 선택 → Loop 노드 → 키 이름"으로 연결.
- Parallelism 을 파라미터·메타 값으로 줄 수 있는지는 PoC P5 [확인 필요]. 우선 고정값.

### 4.3 메타 조회: curl 로 Presto REST API

psql 이 없으므로 Bash 노드에서 Presto 의 HTTP 프로토콜(`POST /v1/statement` → 응답의 `nextUri` 를 따라가며 결과 수집)을 curl 로 직접 호출합니다. 결과를 JSON 배열로 만들어 출력 변수(List)에 씁니다.

```
Bash 노드 ──POST /v1/statement (SELECT … FROM raw_struct.temp.temp_tbl_meta …)──▶ Presto
          ◀── nextUri 반복 (columns + data) ──
   jq 로 [{src_tbl, src_cols, where_cond, tgt_schema, tgt_tbl, run_name}, …] 생성
   where 틀의 {base_dt}·{base_ymd} 를 실제 값으로 치환 (파라미터 안 #…# 재치환에 기대지 않음)
   → ${tbl_list_PATH} 파일에 기록 → Loop in parallel 의 List input
```

| 항목 | 값 |
|---|---|
| 주소 (클러스터 안) | Presto 엔진 서비스 `ibm-lh-lakehouse-presto-01-presto-svc.{네임스페이스}.svc.cluster.local:8443` 형태. 정확한 이름은 watsonx.data 콘솔 엔진 상세 또는 관리자에게 확인. 외부 Route 는 클러스터 밖에서 쓸 때만 필요 |
| 인증 | DBeaver 연결과 같음: IBM 로그인 → 사용자/비밀번호, OpenShift 로그인 → `ibmlhapikey_사용자` / API 키 ([`dbeaver_presto_ssl`](../dbeaver_presto_ssl)) |
| 인증서 | 클러스터 내부 CA 파일이 있으면 `PRESTO_CACERT`, 데모에서만 `PRESTO_INSECURE=1` |
| 크기 | List 출력은 커도 되지만, 항목 값 하나(=Job 파라미터)는 2K 이하. 스크립트가 1,900자 넘는 값을 경고 |

나중에 메타를 PostgreSQL 로 옮기면: watsonx.data Presto 에 PostgreSQL 카탈로그를 붙여 **읽기만** 같은 방식으로 계속 쓰거나(페더레이션은 SELECT 만 [기존 설계 검증], 허용 여부 확인 필요), 관리자가 psql 을 반입하면 기존 설계대로 psql 로 바꿉니다.

### 4.4 실행 기록

| 시기 | 방법 |
|---|---|
| 데모 (메타가 Iceberg) | Loop **안**에서 Iceberg 테이블에 INSERT 하지 않음 (동시 쓰기 충돌). 결과는 Run tracker·Jobs 화면, Loop 뒤 Bash 1개에서 건수 확인, 필요하면 `cpdctl dsjob list-jobruns` 로 상태 조회 ([복사용 코드 4](복사용_코드.md#4-cpdctl-로-job-run-확인)) |
| 운영 (PostgreSQL + psql) | 기존 설계대로 시작·성공·실패 이벤트 행 추가, `v_run_latest`·`v_watermark` 로 상태·다음 증분 시작점 계산 |

### 4.5 오류 처리·재실행

- Loop 안 Run DataStage job 노드는 **Continue pipeline on error** → 한 테이블이 실패해도 나머지는 계속 (Loop·파이프라인 최종 상태는 PoC P8).
- 재실행은 **같은 base_dt 로 그 테이블만** 다시 실행. Before SQL 이 base_dt 를 지우고 다시 쓰므로 중복이 생기지 않습니다 (멱등).
- Job 생성 실패(Flow 없음·컴파일 실패)는 오류 정책으로 안 잡히고 Exception handler 로 잡힙니다 (기존 설계 매뉴얼 7.1).
- 자동 재시도 속성은 노드에 없습니다 → 필요하면 Loop in sequence + Terminate loop 로 구현 (기존 설계 검증).

### 4.6 시간대 주의

- 컨테이너는 보통 UTC 로 돕니다. base_dt 를 "어제"로 계산할 때 KST 기준인지 확인 (00시~09시 사이 실행이면 날짜가 하루 어긋날 수 있음).
- `ld_dtm`(Transformer 의 현재 시각)이 UTC 로 찍히는지 첫 적재 후 확인 → KST 가 필요하면 Job 환경 변수 `TZ=Asia/Seoul` 또는 +9시간 보정 [확인 필요].
- 원천 날짜·시각이 RAW 에서 9시간 밀려 보이지 않는지 첫 적재 때 대조 (Presto 세션 시간대·Parquet 기록 방식 영향) [확인 필요].

---

## 5. Job 구조

### 5.1 Job 개수와 이름 [제안]

| Flow | Job | 대상 시스템 | 조회 모양 |
|---|---|---|---|
| `src2raw_mssql` | `src2raw_mssql` (필요하면 `_full` / `_incr` 로 Job 만 2개) | LIMS1·LIMS2, MES(2012/2019), MX, SCP, CAMS, BCMS, BSCM, CRMS (+ EQUIS 임시 C안) | `SELECT #src_cols# FROM #src_tbl# t WHERE #where_cond#` |
| `src2raw_mssql_ct` | 같음 | Change Tracking 대상 테이블 (있을 때만) | `CHANGETABLE` 조인 SQL |
| `src2raw_ora` | 같음 | SHE, SRM | 같은 틀 + 분할 읽기 |
| `src2raw_db2` | 같음 | EAM | 같은 틀 (ROWSTAMP 증분) |
| `src2raw_mysql` | 같음 | LAS | 같은 틀 |
| `src2raw_sfdc` | 같음 | SFDC | SOQL (Salesforce 커넥터) |
| `src2raw_veeva_*` | 같음 | EQUIS | 3.4 결정 후 |
| `src2raw_sap_*` | 같음 | ERP, MDM | SAP 커넥터 (담당 확인) |
| (암호화 전용) | 테이블별 | 민감 컬럼 테이블 | 컬럼을 정의한 전용 Job |

- 설계서는 적재 방식별로 Job 을 나눕니다(`src2raw_{db}_{full|incr}`). 조회 SQL 틀이 같으므로 **Flow 는 DB 유형별 1개**로 두고, 방식별로 나눠 보고 싶으면 같은 Flow 로 Job 만 2개 만들면 됩니다 (Flow 1 : Job N).
- 테이블마다 방식이 달라도 `where_cond` 만 바뀌므로 Loop 안에서 Job 을 고르는 분기가 필요 없습니다 → 반복당 노드 1개 유지.

### 5.2 Job 파라미터 (데모 ↔ 설계 대응)

확정은 담당 범위가 아니므로 **대응표**로만 정리합니다.

| 파라미터 | 데모 | 설계서 | 값 예 | 메모 |
|---|---|---|---|---|
| `base_dt` | ✔ | ✔ | `2026-12-17` | 파티션·삭제 키. 재실행해도 같음 |
| `btch_id` | (관리 컬럼용 필요) | ✔ `batch_id` | 마스터에서 1회 생성 | 재실행하면 새 값 |
| `src_sys_cd` | (관리 컬럼용 필요) | ✔ | `LIMS2` | 대문자 코드값 |
| `src_tbl` | ✔ (스키마.테이블) | ✔ | `dbo.COUNTRY` | 메타의 스키마·테이블을 합쳐 전달 |
| `src_cols` | (데모는 `*`) | ✔ | `[COUNTRY_CD] AS [country_cd], …` | **2K 한도** |
| `where_cond` | ✔ | ✔ | `1=1` / 증분 조건 | 2K 한도, `#` 넣지 않기 |
| `tgt_schema` | ✔ | (raw_tbl 에 포함) | `lims2` | |
| `tgt_tbl` | ✔ | ✔ `raw_tbl` | `country` | |
| `DSJobInvocationId` | - | ✔ | `lims2.country` | Run 이름으로 보임 → Jobs 화면에서 테이블별로 찾기 쉬움 |
| Parameter Set | - | ✔ | 카탈로그, 접속 이름 | 개발/운영 값 세트 |

**2K 한도 대응** (컬럼이 많은 테이블의 `src_cols`): 컬럼 목록 생성 SQL 결과의 `src_cols_len` 이 1,900 을 넘는 테이블만 골라 ① 원천 쪽 뷰(고객 협의), ② 관리자 한도 상향(PoC P7), ③ Oracle 커넥터의 "SQL 을 파일에서 읽기" 중 하나로 처리합니다.

### 5.3 Job 설정 [제안]

| 설정 | 값 | 이유 |
|---|---|---|
| 환경 변수 `$OSH_PRINT_SCHEMAS` | `true` | 실행 로그에 Link 별 실제 스키마(**컬럼 순서·타입**)가 찍힘 → Ingest 위치 확인, RCP Job 실행 계보에도 필요 |
| `DSJobInvocationId` | 테이블명 | Run 구분 |
| 실행 환경 | 기본 | 대용량만 파티션 수(`APT_WLM_PARTITION_COUNT`) 조정 |
| 시간대 | 4.6 확인 결과에 따라 `TZ` | ld_dtm |

---

## 6. ETL (Flow) 설계

### 6.1 범용 수집 Flow 캔버스

```
[원천 커넥터] ──RCP──▶ [Transformer] ──RCP──▶ [IBM watsonx.data Presto 커넥터]
 조회: SQL 문                  관리 컬럼 4개만 정의          Write mode : Ingest
 SELECT #src_cols#             btch_id    ← btch_id        Table action: Append
   FROM #src_tbl# t            base_dt    ← base_dt(날짜)   테이블 : raw_struct.#tgt_schema#.#tgt_tbl#
  WHERE #where_cond#           ld_dtm     ← 현재 일시       Before SQL : DELETE … WHERE base_dt = DATE '#base_dt#'
 컬럼 정의 0개                  src_sys_cd ← src_sys_cd     컬럼 정의 0개
```

- **모든 Link 에서 RCP 켜기**. 하나라도 꺼지면 원천 컬럼이 오류 없이 빠지고 관리 컬럼만 적재됩니다 (기존 설계 FAQ Q7).
- 원천 테이블 별칭은 `t` 로 고정합니다 (Oracle `XMLTYPE` 처럼 별칭이 필요한 식이 있음).
- Flow 를 고치면 **Compile** 후 파이프라인 실행 (미컴파일 Flow 의 동작은 PoC A12).

### 6.2 컬럼 순서 규칙 (가장 중요)

Ingest 가 위치로 맞추므로 **Transformer 출력 순서 = RAW DDL 순서** 여야 합니다 [현장].

| 단계 | 규칙 |
|---|---|
| RAW DDL | 관리 컬럼 4개 → 원천 컬럼(원천 `column_id` 순서). 지금 DDL 이 이 모양 |
| 조회 SQL | `src_cols` 를 원천 `column_id` 순서로 생성 (`SELECT *` 도 같은 순서지만 원천에 컬럼이 추가되면 바로 깨짐) |
| Transformer | RCP 로 넘어온 컬럼 + 정의한 관리 컬럼 4개 → **실제 출력 순서를 `$OSH_PRINT_SCHEMAS` 로그로 확인** |
| 생성기 | `type_converting` 은 관리 컬럼을 **맨 뒤**에 둠 → 확인된 Transformer 출력 순서에 맞춰 생성기 옵션을 하나로 통일 |

Transformer 출력 순서가 DDL 과 다르게 나오면 **B안**: Transformer 를 빼고 조회 SQL 맨 앞에서 관리 컬럼을 만듭니다. 순서를 SQL 이 100% 정합니다.

```sql
-- B안 (MS SQL 예): 관리 컬럼을 원천 SQL 에서 생성
SELECT CAST('#btch_id#' AS varchar(50))    AS btch_id,
       CAST('#base_dt#' AS date)           AS base_dt,
       CAST(SYSDATETIME() AS datetime2(6)) AS ld_dtm,
       CAST('#src_sys_cd#' AS varchar(20)) AS src_sys_cd,
       #src_cols#
  FROM #src_tbl# t
 WHERE #where_cond#
```

B안은 `ld_dtm` 이 원천 DB 서버 시각이 되므로 원천 시간대를 확인합니다.

### 6.3 조회 컬럼 목록 (`src_cols`) 규칙

- 원천 컬럼 사전에서 **자동 생성** (손으로 쓰지 않음) — [복사용 코드 8](복사용_코드.md#8-조회-컬럼-목록-src_cols-생성-원천에서-실행)
- 모든 컬럼에 **소문자 별칭** (`[COL] AS [col]`, Oracle·Db2 는 `"COL" AS "col"` — 따옴표가 없으면 다시 대문자가 됨)
- **위험 타입만 CAST**, 나머지는 별칭만. 규칙은 `type_converting` 의 DDL 타입과 같은 결과가 나오게 맞춤

| DB | 원천 타입 | 조회 식 | RAW 타입 (type_converting) |
|---|---|---|---|
| MS SQL | `datetime2(7)`, `time(7)` | `CAST(c AS datetime2(6))`, `CAST(c AS time(6))` | timestamp, time |
| MS SQL | `tinyint`, `smallint` | `CAST(c AS int)` | integer |
| MS SQL | `money`, `smallmoney` | `CAST(c AS decimal(19,4))`, `decimal(10,4)` | decimal(19,4), (10,4) |
| MS SQL | `uniqueidentifier` | `CAST(c AS varchar(36))` | varchar |
| MS SQL | `xml`, `text`, `ntext`, `sql_variant` | `nvarchar(max)` / `varchar(max)` / `nvarchar(4000)` | varchar |
| MS SQL | `image`, `hierarchyid`, `geography`/`geometry`, `timestamp`(rowversion) | `varbinary(max)`, `varbinary(892)`, `.STAsBinary()`, `binary(8)` | varbinary |
| MS SQL | `bit`, `datetimeoffset` | 그대로 (P1 에서 결과 확인) | boolean, timestamp with time zone |
| Oracle | `NUMBER` (정밀도 없음) | `CAST(c AS NUMBER(38,10))` | decimal(38,10) |
| Oracle | `FLOAT` | `CAST(c AS BINARY_DOUBLE)` | double |
| Oracle | `TIMESTAMP(7~9)` / `WITH LOCAL TIME ZONE` | `CAST(c AS TIMESTAMP(6))` | timestamp |
| Oracle | `INTERVAL`, `ROWID`, `XMLTYPE` | `TO_CHAR`, `ROWIDTOCHAR`, `t."C".getClobVal()` | varchar |
| Oracle | `CHAR`, `CLOB`, `DATE` | 그대로 (CHAR 공백·LOB Array size 확인) | varchar, varchar, timestamp |
| Db2 | `SMALLINT` (Maximo YORN 등) | `CAST(c AS INTEGER)` | integer |
| Db2 | `TIMESTAMP(7~12)`, `DECFLOAT`, `XML` | `TIMESTAMP(6)`, `DOUBLE`, `XMLSERIALIZE` | timestamp, double, varchar |
| MySQL | unsigned `bigint`, `bit`, `year`, `json`/`enum`/`set` | `DECIMAL(20,0)`, `UNSIGNED`, `SIGNED`, `CHAR` | P1 에서 확인 |

오류 없이 값이 바뀌는 경우(시각 7→6자리, NUMBER 반올림, CHAR 공백)는 실행 오류로 드러나지 않으므로 첫 적재 때 대조로 잡습니다 (기존 설계 FAQ Q11-2).

### 6.4 증분 조건 (`where_cond`)

메타에는 **틀**만 넣고(`where_tmpl`), 실제 값은 Bash 노드가 채웁니다. 자리표시: `{base_dt}` = `2026-12-17`, `{base_ymd}` = `20261217`.

| DB | 하루 구간 틀 (반열린 구간 `>= 시작 AND < 끝`) |
|---|---|
| MS SQL | `UPD_DT >= '{base_ymd}' AND UPD_DT < DATEADD(day, 1, '{base_ymd}')` |
| Oracle | `UPD_DT >= TO_DATE('{base_ymd}','YYYYMMDD') AND UPD_DT < TO_DATE('{base_ymd}','YYYYMMDD') + 1` |
| Db2 | `CHANGEDATE >= TIMESTAMP('{base_dt}','00:00:00') AND CHANGEDATE < TIMESTAMP('{base_dt}','00:00:00') + 1 DAY` |
| MySQL | `upd_dt >= '{base_dt}' AND upd_dt < '{base_dt}' + INTERVAL 1 DAY` |
| 전체 적재 | `1=1` (또는 비워 두면 스크립트가 `1=1`) |

- 컬럼에 함수를 씌우지 않아야 원천 인덱스를 탑니다.
- 데모는 base_dt 하루 구간으로 충분합니다. 운영은 기존 설계대로 **실행 기록의 마지막 성공 끝값(워터마크)부터** 읽는 방식(Q20)이라 하루를 건너뛰어도 빠지는 구간이 없습니다. Maximo `ROWSTAMP`, MS SQL Change Tracking 처럼 시각이 아닌 값은 워터마크 방식만 가능.
- 수정일시로는 **삭제**를 못 잡습니다 → 주기적 전체 대사 또는 Change Tracking.

### 6.5 타겟 (IBM watsonx.data Presto 커넥터) 설정

| 속성 | 값 | 메모 |
|---|---|---|
| Write mode | Ingest | Presto 미사용, Parquet 직접 기록 + MDS 등록 [문서] |
| Table action | **Append 만** | Replace 는 스키마가 바뀔 수 있고, Append 도 테이블이 없으면 새로 만듦 → `tgt_tbl` 오타가 새 테이블이 되지 않게 Bash 에서 메타·DDL 일치 확인 |
| 테이블 | `raw_struct.#tgt_schema#.#tgt_tbl#` | 카탈로그는 Parameter Set 값 권장 |
| Before SQL | `DELETE FROM raw_struct.#tgt_schema#.#tgt_tbl# WHERE base_dt = DATE '#base_dt#'` | Ingest 와 함께 도는지 PoC P3. 안 되면 SQL 실행 Job 으로 먼저 DELETE |
| 파티션 | `base_dt` | DDL 에 `partitioning = ARRAY['base_dt']` (type_converting 기본값) → 파티션 단위 삭제 |
| 동시성 | 같은 테이블 Run 은 1개만 | Iceberg 동시 쓰기 미지원 |

### 6.6 적재 후 확인

[복사용 코드 6](복사용_코드.md#6-presto-적재-확인-쿼리) 의 쿼리로 확인합니다.

| 확인 | 기준 |
|---|---|
| 건수 | 원천 조회 건수 = RAW 해당 base_dt 건수 |
| 컬럼 순서·타입 | `information_schema.columns` 순서 = 조회 순서 |
| 값 | 소수 자릿수, 시각 6자리, 9시간 밀림 여부, 한글, CHAR 공백 |
| 커밋 | `"{테이블}$snapshots"` 에 DELETE 1개 + Append 1개, `"{테이블}$files"` 가 `base_dt=` 경로 |
| 재실행 | 같은 base_dt 로 2번 돌려도 건수 그대로 |

### 6.7 대용량 테이블

- Oracle·Db2 는 커넥터 분할 읽기, MS SQL 은 문서화된 분할 읽기가 없어 단일 스트림 시간을 먼저 측정 (PoC A1·A2).
- 분할 수만큼 원천 세션이 늘어납니다 → 원천 상한 안에서.
- 초기 적재는 구간을 나눠 여러 Run 으로 (같은 테이블이면 **순차**).

---

## 7. 기존 설계와 현장 결과가 다른 곳

설계 담당자와 공유하면 좋을 항목입니다.

| # | 설계 | 현장 | 반영 제안 |
|---|---|---|---|
| 1 | Ingest 가 컬럼 **이름**으로 맞추는지 PoC ① 대상 | 자리를 바꾸면 오류 → **위치 기준** | 조회 순서 = DDL 순서 규칙 고정 (6.2), PoC P1 의 "순서 일부러 다르게" 항목은 결과 확정 |
| 2 | Insert(Presto 경유)는 마지막 대안 | 1분 80건 수준 | 대안에서 사실상 제외 |
| 3 | Bash 노드에서 psql 로 메타 조회·기록 | psql·python 없음 (curl, jq, cpdctl 만) | psql 반입(관리자) 요청 + 그 전까지 curl → Presto REST (4.3) |
| 4 | 메타·실행 기록 PostgreSQL | 데모는 Iceberg 임시 테이블 | 병렬 Loop 안 Iceberg 기록 금지 (4.4) |
| 5 | 관리 컬럼은 Transformer 출력 뒤쪽 그림 | DDL 은 관리 컬럼 맨 앞, `type_converting` 생성기는 맨 뒤 | Transformer 실제 출력 순서 확인 후 DDL·생성기 통일 |
| 6 | 카탈로그 `raw_iceberg` | `raw_struct` 로 변경 | 생성기·문서 일괄 수정 |

---

## 8. 리스크 Top 10

| # | 리스크 | 영향 | 대응 |
|---|---|---|---|
| 1 | SaaS 원천(EQUIS, SFDC) 인터넷 경로 (Airgap) | 수집 불가 | 인프라 담당에게 프록시·방화벽 먼저 확인 |
| 2 | Oracle 11.2 / 12.2 가 5.4 문서 지원 버전 밖 | 연결 불가 또는 지원 거부 | SHE·SRM 연결 테스트 최우선, Generic JDBC 대안 |
| 3 | MES SQL Server 2012 TLS 1.2 | 연결 오류 | 원천 TLS 1.2 패치 확인 |
| 4 | MySQL 8.4 Community 지원 목록 밖 | 연결 불가 | Generic JDBC + Connector/J |
| 5 | Ingest 위치 기준 + 원천 컬럼 추가 | Run 실패 또는 값이 다른 컬럼에 적재 | 컬럼 목록 명시, 원천 사전 ↔ RAW 정기 비교 |
| 6 | Job 파라미터 2K | 넓은 테이블 실패 | `src_cols_len` 점검, 뷰·한도 상향 |
| 7 | 운영 원천 부하 | 업무 영향 | Parallelism·분할 수·시간대 상한 합의 |
| 8 | 시간대 (UTC/KST) | base_dt 하루 어긋남, ld_dtm·값 9시간 차이 | 첫 적재 대조, TZ 설정 |
| 9 | Ingest 직후 Presto 캐시 | QG 건수 대조가 틀려 보임 | 확인 전 대기 또는 캐시 설정 확인 |
| 10 | LOB·특수 타입 | Run 실패, 느림 | CAST 규칙, LOB 테이블 Array size = 1 |

---

## 9. 진행 순서 체크리스트

### 단계 0. 환경 5분 점검

- [ ] Bash 노드에서 [복사용 코드 1](복사용_코드.md#1-bash-노드-런타임-점검) 실행 → curl·jq 버전, Presto 내부 주소 도달(HTTP 200/401), 쓰기 가능 경로, 환경 변수 이름 기록
- [ ] 기존 설계 문서 `DataStage_Job_개념도` 의 "5분 점검" (Compile 만으로 Job 생성 여부, Run DataStage job 노드 선택 목록, optimized runner 여부)
- [ ] watsonx.data Presto 커넥터 Write mode 목록에 Ingest 확인, Presto 엔진 종류(Java/C++)·버전

### 단계 1. LIMS2 데모 완성

- [ ] 메타 테이블 만들기 + LIMS2 테스트 테이블 2~3개 등록 ([복사용 코드 5](복사용_코드.md#5-메타-테이블-ddl--샘플-presto))
- [ ] `src2raw_mssql` Flow (6.1) — 데모는 `SELECT TOP (500) …`
- [ ] `get_tbl_list` Bash 노드 (복사용 코드 2) → 출력 `tbl_list` (List)
- [ ] Loop in parallel(2) → Run DataStage job, 파라미터 연결
- [ ] `check_result` Bash 노드 (복사용 코드 3)

### 단계 2. 데모로 PoC 결과 기록 (기존 PoC 점검표 기준)

- [ ] P1: 위험 타입 테이블로 값·순서·`$snapshots`·`$files` 확인 (`$OSH_PRINT_SCHEMAS` 로그 포함)
- [ ] P2: 입력 컬럼이 RAW 보다 많을 때/적을 때, 없는 테이블명일 때 Append 동작
- [ ] P3: 같은 base_dt 2번 실행 → 건수 그대로, 스냅샷 DELETE + Append
- [ ] P4: List 출력 → Loop → 항목 키가 Job 파라미터로 들어가는지 (테이블 많을 때 포함)
- [ ] 시간대: base_dt, ld_dtm, 원천 시각 대조

### 단계 3. MS SQL 나머지 연결

- [ ] LIMS1, BSCM (2017) → MX, SCP, CAMS, BCMS, CRMS (2019) → MES 2019 → **MES 2012 (TLS)**
- [ ] 시스템마다 컬럼 목록 생성 SQL 실행 → `src_cols_len` 1,900 초과 테이블 목록

### 단계 4. Oracle · Db2 · MySQL

- [ ] SHE(11.2.0.4), SRM(12.2.0.1) Test connection → 안 되면 Generic JDBC
- [ ] EAM: Db2 for DataStage 라이선스 설정 확인, ROWSTAMP/CHANGEDATE 증분 방식 결정
- [ ] LAS: 에디션·실제 원천 확인 → MySQL 또는 Generic JDBC

### 단계 5. SaaS · SAP

- [ ] 인터넷 경로 확인 (Veeva, Salesforce)
- [ ] EQUIS: 3.4 A안 소량 PoC, 초기 대량분 방식 협의
- [ ] SFDC: Salesforce 커넥터 테스트
- [ ] SAP: 담당 확인, RFC SDK·권한 요청

---

## 10. 누구에게 무엇을 확인할지

| 대상 | 확인할 것 |
|---|---|
| 설계 담당자 | 7장 차이 반영, Job 파라미터 확정(2K 대응 포함), 관리 컬럼 위치, Flow 1 : Job N 방식 괜찮은지, SAP·Veeva 담당 |
| 플랫폼 관리자 | Presto 내부 서비스 이름·인증서, psql 반입(`DS_EXTRA_CONFIG_SH` 절차), Db2 for DataStage 라이선스, JDBC 드라이버 업로드, user variable 크기 한도 상향, 클러스터 출발 IP, 인터넷 프록시, Presto 캐시 설정 |
| 원천 DBA | 3.6 표 (접속 정보, 계정, 세션 상한, 시간대, TLS, 변경 식별 컬럼) |
| Veeva·Salesforce 관리자 | API 계정·권한, burst 한도, Scheduled Data Export 가능 여부 |
| SAP Basis | RFC 사용자·권한, 추출 ABAP 배포 |

---

## 11. 참고 문서

**기존 설계 문서**: `RAW_존_설계도.html`, `RAW_반복실행_예시.html`, `RAW_BRONZE_설계_FAQ.html`, `PoC_점검표.html`, `설계_구현가능성_검증.html`, `DataStage_Job_개념도.html`, `DataStage_Pipeline_Flow_매뉴얼.html`, `DataStage_101_학습가이드.html`

**IBM**

- Known issues and limitations for Orchestration Pipelines (5.4): https://www.ibm.com/docs/SSNFH6_5.4.x/wsj/getting-started/known-issues-pipelines.html
- Configuring pipeline nodes: https://www.ibm.com/docs/SSQNUZ_5.2.x/wsj/analyze-data/ml-orchestration-config.html
- IBM watsonx.data Presto connection: https://www.ibm.com/docs/en/DSXDOC/wsj/manage-data/conn-watsonxd.html
- Oracle connection (5.4): https://www.ibm.com/docs/en/SSQNUZ_5.4.x/wsj/manage-data/conn-oracle.html
- Microsoft SQL Server connection: https://www.ibm.com/docs/SSQNUZ_4.7.x/wsj/manage-data/conn-sql-server.html
- MySQL connection: https://www.ibm.com/docs/SSQNUZ_4.7.x/wsj/manage-data/conn-mysql.html
- IBM Db2 (optimized) connection: https://ibm.com/docs/en/SSQNUZ_4.8.x/wsj/manage-data/conn-db2-optimized.html
- Salesforce API for DataStage connection: https://www.ibm.com/docs/en/DSXDOC/wsj/manage-data/conn-salesforce-optimized.html
- Installing third-party libraries in DataStage (5.4): https://www.ibm.com/docs/SSNFH6_5.4.x/svc-datastage/installing-third-party-libraries.html
- Exposing secure route to Presto server (서비스 이름): https://ibm.com/docs/SSDZ38_1.1.x/wxd/admin/expose_secure_route.html
- Known issues for Common core services 5.1 (Ingest 직후 조회 캐시): https://www.ibm.com/support/knowledgecenter/SSNFH6_5.1.x/wsj/getting-started/known-issues-ccs.html
- cpdctl dsjob 명령 (5.4.0): https://github.com/IBM/DataStage/blob/main/dsjob/dsjob.5.4.0.md
- Usage of ROWSTAMP column in Maximo tables: https://www.ibm.com/support/pages/usage-rowstamp-column-maximo-tables

**기타**

- Presto Client REST API: https://prestodb.io/docs/0.286/develop/client-protocol.html
- Oracle JDBC 호환표 (19c): https://docs.oracle.com/en/database/oracle/oracle-database/19/jjdbc/JDBC-getting-started.html
- Java 11+ 와 TLS 1.0/1.1 비활성화로 인한 SQL Server 연결 오류: https://support.inductiveautomation.com/hc/en-us/articles/4417310204813-TLS-v1-0-and-v1-1-Microsoft-SQL-Server-Database-connection-issue
