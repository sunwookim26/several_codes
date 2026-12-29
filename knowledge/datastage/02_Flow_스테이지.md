# 2. Flow 스테이지: 동작 방식과 예시

DataStage Flow(Job) 안에서 데이터를 읽고, 바꾸고, 저장하는 스테이지입니다. Job 을 부르는 쪽은 [01_Pipeline_노드.md](01_Pipeline_노드.md) 에 있습니다. IBM Cloud Pak for Data 기준으로 2026-12-29 에 정리했습니다.

| 표시 | 뜻 |
|---|---|
| **[확인]** | 우리 환경에서 직접 돌려 봄 |
| **[문서]** | IBM 문서에 있는 내용. 우리 환경에서는 아직 안 해 봄 |
| **[일반]** | 널리 알려진 DataStage 동작. 이번에 문서로 다시 확인하지는 못함 |

## Job 은 어떻게 도나

1. Flow 를 컴파일하면 실행할 수 있는 Job 이 됩니다. Flow 만 고치고 컴파일하지 않으면 예전 것이 돕니다 [확인].
2. 스테이지들은 **동시에** 돕니다. 원천에서 다 읽고 나서 저장하는 것이 아니라, 읽은 행이 바로 다음 스테이지로 흘러갑니다 [일반].
3. Execution mode 가 Parallel 이면 데이터를 **파티션**으로 나눠 스테이지마다 여러 벌이 돌고, Sequential 이면 한 벌만 돕니다 [문서]. 우리 환경은 처리 Pod(`px-compute`)가 2개이고 나누는 수도 2입니다 [확인].

그래서 이런 일이 생깁니다.

| 상황 | 이유 |
|---|---|
| 같은 키의 행인데 합쳐지지 않음 | 같은 키가 서로 다른 파티션에 있음. 키 기준 파티션(Hash)이 필요 |
| Transformer 에서 번호를 매기면 겹침 | 행 번호 `@INROWNUM` 이 파티션마다 1부터 시작 [일반] |
| 저장된 순서가 원천과 다름 | 파티션마다 따로 저장. 순서가 필요하면 조회할 때 `ORDER BY` |

### 파티션 방법

기본값 **Auto** 는 앞뒤 스테이지에 맞춰 알아서 고릅니다. 대부분 그대로 두면 됩니다.

| 방법 | 나누는 기준 [문서] | 쓸 때 |
|---|---|---|
| Same | 지금 나뉜 그대로 | 앞에서 이미 맞게 나눴을 때 |
| Round robin | 한 행씩 돌아가며 | 양을 고르게 나눌 때 |
| Hash | 키 값이 같으면 같은 곳 | Join, Aggregator, Remove Duplicates 앞 |
| Modulus | 숫자 키를 나눈 나머지 | Hash 와 같은 목적. 키가 숫자 하나일 때 |
| Range | 키 값의 구간 | 전체 정렬 앞 |
| Entire | 모든 파티션에 전체를 복사 | Lookup 의 작은 참조 데이터 |

## 지금 쓰는 것

### 원천 커넥터 (Db2, MS SQL Server)

SELECT 를 원천에 보내고 결과를 행으로 받습니다.

| 설정 | 값과 이유 |
|---|---|
| SELECT 문 직접 입력 | `SELECT #col_list# FROM #src_table# WHERE #where_cond#`. `#이름#` 은 실행할 때 파라미터 값으로 바뀜 [확인] |
| Runtime column propagation (RCP) | 켬. 컬럼 정의를 적지 않아도 읽은 컬럼이 끝까지 전달됨. **Job 하나로 여러 테이블** 을 적재할 수 있는 이유 [확인] |
| Execution mode | Sequential. 85만 건까지는 나눠 읽어도 빨라지지 않음 [확인] |
| 경고 한도 (Job 설정) | 제한 없음 |

나눠 읽는 설정은 [분할 읽기](../../TODOS/3_분할읽기.md) 에 있습니다.

### REST

HTTP 요청을 보내고 응답을 컬럼으로 내보냅니다.

- 응답 전체를 문자열 컬럼 하나에 넣고, 펼치는 일은 저장한 뒤 Presto 의 JSON 함수로 합니다 [확인].
- 다음 페이지가 없을 때까지 스테이지 안에서 반복할 수 있습니다. 출력 시점을 바꾸지 않으면 마지막 페이지만 남습니다 [확인].
- 설정 예: [VQL 페이징](../veeva_vault/datastage_test/04_VQL_페이징.md)

### Transformer

행마다 식을 계산해 컬럼을 만들고, 조건에 따라 출력 링크를 나눕니다.

| 하려는 것 | 방법 |
|---|---|
| 관리 컬럼 추가 | 출력 컬럼을 새로 만들고 Derivation 에 파라미터나 식. 나머지는 RCP 로 통과 [확인] |
| NULL 을 다른 값으로 | `NullToValue(링크.컬럼, '값')` [일반] |
| 앞뒤 공백 없애기 | `Trim(링크.컬럼)` [일반] |
| 조건에 맞는 행만 보내기 | 출력 링크의 Constraint 에 식 [일반] |
| 중간 계산값 여러 번 쓰기 | Stage variable [일반] |

- RCP 로 통과하는 컬럼은 화면에 보이지 않으므로 식에서 쓸 수 없습니다. 식에 쓸 컬럼은 입력에 직접 정의합니다 [일반].
- 계산할 것이 없으면 Copy, Modify, Filter 가 더 가볍습니다 [일반].

### 저장: watsonx.data (Presto, Iceberg)

**Write mode**

| 모드 | 동작 | 우리에게 |
|---|---|---|
| **Ingest** | Presto 를 거치지 않고 **스토리지에 파일을 바로 쓰고** 테이블에 등록 [문서] | 지금 쓰는 방식. 빠르지만 **컬럼 순서가 테이블과 같아야 함** [확인] |
| Insert | Presto 로 INSERT 실행. 연결 종류에 따라 있기도 하고 없기도 함 | 컬럼 이름을 찾아 넣지만 1분에 약 80건이라 못 씀 [확인] |
| Merge | 키가 같으면 갱신, 없으면 추가 [문서] | Bronze 처럼 최신본만 남길 때 후보. Iceberg 테이블만 되고 Presto C++ 엔진은 안 됨 |
| Update | 키가 같은 행만 갱신 [문서] | 제한은 Merge 와 같음 |
| Static statement | 적어 둔 SQL 실행 [문서] | |

**Table action** [문서]

| 값 | 동작 |
|---|---|
| **Append** | 뒤에 추가. 테이블이 없으면 만듦 |
| Truncate | 데이터만 비우고 추가 |
| Replace | 테이블을 새로 만듦. **컬럼 구조가 바뀔 수 있음** |
| Create | 새로 만듦. 이미 있으면 오류 |

- 우리는 이전 SQL 로 같은 `base_dt` 를 지우고 Append 합니다. 다시 실행해도 쌓이지 않습니다 [확인].
- Append 는 테이블이 없으면 만들어 버리므로, 테이블 이름을 잘못 넘기면 오류 대신 엉뚱한 테이블이 생길 수 있습니다. DDL 을 먼저 만들고 이름을 확인합니다.
- **같은 테이블에 동시에 쓰는 것은 지원하지 않습니다.** Update 와 Merge 가 충돌하면 3번까지 다시 시도합니다 [문서].
- Presto C++ 엔진은 TIME 과 TIMESTAMP 타입을 지원하지 않습니다 [문서].

### Peek

지나가는 행 몇 개를 Job 로그에 찍습니다. 저장하지 않고 값만 볼 때 저장 노드 자리에 둡니다. 긴 JSON 은 로그에서 잘려 보기 어려우므로 임시 테이블에 저장해서 봅니다 [확인].

## 합치기: Join / Lookup / Merge

셋 다 키로 옆에 붙입니다. 차이는 메모리와 정렬입니다.

| | Lookup | Join | Merge |
|---|---|---|---|
| 동작 | 참조 데이터를 **메모리에 모두 올리고** 찾음 [문서] | 양쪽을 키로 정렬해 맞춰 감 [문서] | 기준 데이터 1개에 변경 데이터 여러 개를 붙임 [문서] |
| 정렬 | 필요 없음 | 필요 (키로 나누고 오름차순) | 필요 (키로 나누고 정렬) |
| 알맞은 크기 | 참조가 작을 때 | 양쪽 다 클 때 | 양쪽 다 클 때 |
| 못 찾은 행 [일반] | 계속 / 버림 / 실패 / 따로 보냄 중 선택 | Inner, Left, Right, Full outer 로 정함 | 기준 행을 남길지 정하고, 안 쓰인 변경 행은 따로 받음 |
| 예시 | 거래 데이터에 코드 이름 붙이기 | 주문과 주문 상세 | 마스터에 변경분 반영 |

- 참조가 크면 Lookup 은 메모리를 넘겨 Pod 가 죽을 수 있습니다. 처리 Pod 하나의 메모리 한도는 12Gi 입니다 [확인]. 크면 Join 을 씁니다.
- 두 테이블이 같은 DB 에 있으면 커넥터의 SELECT 에서 SQL 로 조인하는 편이 간단합니다.

## 합치기: Funnel

구조가 같은 데이터 여러 개를 **아래로** 이어 붙입니다 (SQL 의 `UNION ALL`). 컬럼 이름과 타입이 모두 같아야 합니다 [일반].

- **예시**: 공장별로 나뉜 같은 구조의 테이블을 하나로 모으기

## 나누기: Filter / Switch / Copy

| 스테이지 | 동작 [일반] | 예시 |
|---|---|---|
| Filter | WHERE 조건으로 걸러 링크마다 다른 조건을 줌 | 삭제 표시된 행만 따로 저장 |
| Switch | 컬럼 하나의 값으로 갈래를 나눔 | 지역 코드별로 다른 테이블 |
| Copy | 같은 데이터를 여러 링크로 복사 | 저장하면서 한쪽은 Peek 으로 확인 |

원천에서 거를 수 있으면 SELECT 의 `WHERE` 가 먼저입니다. 가져오는 양이 줄어듭니다.

## 줄이기: Aggregator / Remove Duplicates / Sort

| 스테이지 | 동작 [일반] | 예시 |
|---|---|---|
| Aggregator | 키별 합계, 건수, 최대·최소. **Hash** 는 그룹을 메모리에 담아 그룹 수가 적을 때, **Sort** 는 정렬된 입력을 받아 그룹 수가 많을 때 | 날짜별 건수 |
| Sort | 키로 정렬. 메모리가 모자라면 디스크를 씀 | Remove Duplicates 앞 |
| Remove Duplicates | 정렬된 입력에서 키마다 첫 행이나 마지막 행 하나만 남김 | 키 + 수정일로 정렬한 뒤 마지막 행만 남겨 **최신본** 만들기 |

셋 다 같은 키로 Hash 파티션을 해야 결과가 맞습니다. Auto 로 두면 보통 알아서 넣어 줍니다. 결과 건수가 이상하면 여기부터 봅니다.

## 비교하기: Change Capture / Change Apply

이전 데이터와 새 데이터를 키로 비교해 행마다 추가, 삭제, 수정, 같음 표시(`change_code`)를 붙입니다. Change Apply 는 그 표시대로 이전 데이터에 반영합니다 [일반].

- **예시**: 원천에 수정일 컬럼이 없어 전체를 읽어야 할 때, 어제 것과 비교해 바뀐 행만 찾기
- 양쪽을 모두 읽고 정렬하므로 큰 테이블에서는 무겁습니다.

## 그 밖에 알아 둘 것

| 스테이지 | 동작 [일반] | 예시 |
|---|---|---|
| Row Generator | 가짜 행을 만듦 | 원천 없이 저장 노드만 시험. 원천이 운영 서버일 때 유용 |
| Column Generator | 있는 데이터에 가짜 컬럼을 붙임 | 큰 데이터 시험 |
| Head / Tail / Sample | 앞, 뒤, 일부만 남김. **파티션마다** 셈 | 일부만 흘려 보기 |
| Modify | 타입 변환, 컬럼 이름 바꾸기, NULL 처리 | Transformer 보다 가벼움 |
| Pivot | 가로 컬럼을 세로 행으로, 또는 반대로 | `1월`, `2월` 컬럼을 행으로 |
| Checksum | 여러 컬럼으로 비교용 값 하나를 만듦 | 행이 바뀌었는지 빠르게 비교 |
| Surrogate Key Generator | 겹치지 않는 번호를 만듦 | 대리키 |
| Slowly Changing Dimension | 차원 테이블의 이력을 관리 | 유효 시작일 / 종료일 |
| Hierarchical | JSON, XML 을 펼치거나 만듦 | 응답을 저장하기 전에 펼치기 |
| Sequential file | CSV 같은 파일. 파일 하나는 기본으로 한 벌만 읽음 [문서] | 파일 원천 |
| Data Set | DataStage 전용 중간 파일. 나뉜 상태가 그대로 남음 | 큰 Job 을 둘로 나눌 때 |

## 존별로 쓸 만한 것

| 하는 일 | 스테이지 |
|---|---|
| RAW: 원천 그대로 + 관리 컬럼 | 원천 커넥터 → Transformer → Presto (지금 구조) |
| 최신본만 남기기 | Sort → Remove Duplicates, 또는 Presto 의 Merge. 데이터가 이미 Iceberg 에 있으면 SQL `row_number()` 가 더 간단 |
| 코드 이름 붙이기 | Lookup |
| 바뀐 행 찾기 | Change Capture |

읽는 곳과 쓰는 곳이 모두 watsonx.data 이면 데이터를 DataStage 로 꺼내지 않고 SQL 로 처리하는 ELT 실행 방식도 있습니다 [문서]. 이 조합에서 되는지는 확인해야 합니다.

## 참고한 IBM 문서

- [Partitioning and collecting data in DataStage](https://dataplatform.cloud.ibm.com/docs/content/dstage/dsnav/topics/partitioning.html)
- [Join stage in DataStage](https://dataplatform.cloud.ibm.com/docs/content/dstage/com.ibm.swg.im.iis.ds.parjob.dev.doc/topics/c_deeref_Join_Stage.html?audience=wdp&context=cpdaas)
- [Merge Stage in DataStage](https://dataplatform.cloud.ibm.com/docs/content/dstage/com.ibm.swg.im.iis.ds.parjob.dev.doc/topics/c_deeref_Merge_Stage.html)
- [Aggregator stage: Stage tab](https://dataplatform.cloud.ibm.com/docs/content/dstage/com.ibm.swg.im.iis.ds.parjob.dev.doc/topics/c_deeref_Stage_Page_aggregator_stage.html)
- [Sequential file](https://www.ibm.com/docs/en/cloud-paks/cp-data/4.6.x?topic=datastage-sequential-file)
- [IBM watsonx.data Presto connection](https://www.ibm.com/docs/en/DSXDOC/wsj/manage-data/conn-watsonxd.html)
- [ELT run mode](https://www.ibm.com/docs/en/DSXDOC/dstage/dsnav/topics/elt-mode.html)
