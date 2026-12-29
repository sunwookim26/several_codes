# 1. Pipeline 노드: 동작 방식과 예시

Orchestration Pipelines 캔버스에 놓는 노드입니다. Job 안에서 데이터를 처리하는 스테이지는 [02_Flow_스테이지.md](02_Flow_스테이지.md) 에 있습니다. IBM Cloud Pak for Data 기준으로 2026-12-29 에 정리했습니다.

| 표시 | 뜻 |
|---|---|
| **[확인]** | 우리 환경에서 직접 돌려 봄 |
| **[문서]** | IBM 문서에 있는 내용. 우리 환경에서는 아직 안 해 봄 |
| **[일반]** | 널리 알려진 동작. 이번에 문서로 다시 확인하지는 못함 |

IBM 문서는 4.5 ~ 5.4 버전과 클라우드용이 섞여 있습니다. 우리 버전과 화면이나 숫자가 다를 수 있습니다.

## 먼저 볼 것: 지금 구조에 영향을 주는 내용

| 내용 | 우리에게 뜻하는 것 |
|---|---|
| **파라미터와 사용자 변수는 이름까지 합쳐 2KB** 를 넘을 수 없음 [문서] | 컬럼이 많은 테이블의 `col_list` 가 걸릴 수 있음. 한도는 관리자 설정으로 늘릴 수 있음 |
| Bash 출력을 고정된 글자로 넘기면 1KB 부터 경고, 2KB 부터 오류. `list_expression` 출력은 커도 됨 [문서] | 테이블 목록은 String 이 아니라 **List** 로 넘김. 91개까지 문제없었음 [확인]. 목록이 2KB 를 넘는 경우는 아직 안 해 봄 |
| List 항목이 JSON 이면 Loop 가 키별로 나눠 줄 수 있음 [문서] | 테이블 이름만이 아니라 `{"tbl": ..., "where_cond": ...}` 를 한 번에 넘기는 구조가 가능해 보임. 1/8 이후 시험 |
| 노드의 입력값은 대부분 "다른 노드의 출력" 이나 "식" 으로 넣을 수 있음 [문서] | 메타에 Job 경로를 적어 두고 그 값으로 실행하는 방법. Job 칸에서도 되는지는 문서에 분명하지 않아 시험 필요 |
| 같은 테이블에 동시에 쓰는 것은 지원하지 않음 [문서] | 병렬 Loop 는 회차마다 테이블이 다르므로 괜찮음. 실패 기록처럼 한 테이블에 모이는 것만 재시도가 필요 |
| 파이프라인 Job 은 72시간 안에 끝나야 함 [문서] | 큰 테이블 첫 적재를 한 파이프라인에 몰아 넣지 않음 |

## 한눈에 보기

| 하고 싶은 것 | 노드 |
|---|---|
| 적재 Job 실행 | Run DataStage job |
| 메타 조회, 값 만들기, 로그 남기기 | Run Bash script |
| 테이블마다 반복 | Loop in sequence / Loop in parallel |
| 다른 파이프라인 부르기 | Run Pipelines job |
| 여러 갈래를 모으기 | Wait for all results / Wait for any result |
| 파일이 올 때까지 기다리기 | Wait for file |
| 여러 노드가 같이 쓸 값 만들기 | Set user variables |
| 도중에 멈추기 | Terminate pipeline / Terminate loop |
| 실패했을 때 한 곳에서 처리 | Error handling |
| 결과 알리기 | Send email |

## Run DataStage job

컴파일된 Job 을 한 번 실행하고, 끝날 때까지 기다렸다가 상태를 돌려줍니다.

| 항목 | 내용 |
|---|---|
| 입력 | Job, 파라미터 값, 파라미터 세트, 환경 변수, 런타임 환경, 오류 정책 [문서] |
| 출력 | Job, Job run, Job name, Execution status, Status message [문서] |
| 파라미터 타입 | List, Date, Time, Timestamp 는 String 으로 넘어감. Encrypted 는 지원 안 함 [문서] |

**예시**

- Job 하나로 여러 테이블 적재: `src_table`, `tgt_tbl`, `where_cond` 를 파라미터로 받고 Loop 안에서 값을 바꿔 부름 [확인]
- 이번 실행만 다른 런타임 환경 쓰기: 환경 변수 `DSJobRunEnvironmentName` 에 환경 이름. 프로젝트와 Job 의 기본값보다 우선함 [문서]
- 실행 이력에서 테이블을 구분하기: 파라미터 `DSJobInvocationId` 에 테이블 이름을 넣으면 Job 상세 화면에 그 이름으로 보임 [문서]

**주의**

- Flow 를 고치면 **컴파일** 해야 반영됩니다 [확인].
- 데이터가 적어도 시작과 마무리에 30초쯤 걸립니다 [확인]. 작은 테이블이 많으면 [병렬 Loop](../../TODOS/4_병렬Loop.md) 가 빠른 이유입니다.
- 노드와 Flow 에 같은 환경 변수가 있을 때 어느 쪽이 이기는지는 문서끼리 내용이 다릅니다. 한 곳에만 넣습니다.

## Run Bash script

작은 컨테이너에서 스크립트를 실행합니다. `/tmp` 에 만든 파일은 다음 노드에서 보이지 않는다고 보고, 값은 출력 변수로 넘깁니다 [일반].

| 항목 | 내용 |
|---|---|
| 입력 | 스크립트, 환경 변수. 스크립트 안에서 `"$이름"` 으로 씀 |
| 출력 변수 | `이름` 을 만들면 `이름_PATH` 라는 파일 경로가 생김. **그 파일에 쓴 내용이 출력값** [확인] |
| 그 밖의 출력 | Return value, Standard output, Standard error, Execution status, Status message [문서] |

```bash
# 출력 변수 base_dt (String) 를 만든 경우
printf '%s' "$(TZ=KST-9 date +%F)" > "$base_dt_PATH"

# 출력 변수 target_list (List) 를 만든 경우
printf '%s' '["table_a","table_b"]' > "$target_list_PATH"
```

**주의**

- `echo` 로 찍은 것은 로그(Standard output)일 뿐 출력 변수에 들어가지 않습니다.
- 환경 변수는 큰따옴표로 감쌉니다. 값에 띄어쓰기나 따옴표가 있어도 깨지지 않습니다.
- 우리 환경에는 `curl`, `jq`, `cpdctl` 만 있습니다. Java, Python, psql 은 없습니다 [확인].
- `-l`, `-la` 같은 일부 옵션은 보안 검사 때문에 오류가 날 수 있습니다 [문서].
- 약 4MB 를 넘는 로그는 잘립니다 [문서]. 응답 전체를 로그로 찍지 않습니다.
- 환경 변수는 128KB 를 넘을 수 없습니다 [문서].

## Loop in sequence / Loop in parallel

안에 넣은 노드들을 항목 수만큼 반복합니다.

| | Loop in sequence | Loop in parallel |
|---|---|---|
| 순서 | 하나가 끝나야 다음 | 서로 상관없이 동시에 |
| 입력 | List, 구분자로 나눈 글자, 숫자 범위 [문서] | List, 구분자로 나눈 글자 [문서] |
| Parallelism | 없음 | 동시에 돌 최대 수. 1 이상 |
| 알맞은 곳 | REST API 처럼 호출 한도가 있는 원천, 순서가 중요한 작업, 3번까지 다시 시도 | 서로 다른 테이블 적재 |
| 우리 결과 [확인] | 91개 49분 18초 | 91개 약 14분 (Parallelism 5) |

**안에서 쓸 수 있는 값** [문서]

| 식 | 값 |
|---|---|
| `tasks.<Loop 노드 ID>.loop.item` | 지금 항목. 화면에서 고르면 자동으로 들어감 |
| `tasks.<Loop 노드 ID>.loop.counter` | 몇 번째 회차인지 |

**Loop 가 끝난 뒤의 값**: `control_break_node_id`, Execution status, Status message. `control_break_node_id` 에 값이 있으면 **모든 회차가 끝까지 돌지는 않은 것**입니다 [문서].

**예시: 항목이 JSON 인 List** (아직 안 해 봄)

```json
[{"tbl": "table_a", "job_key": "std"}, {"tbl": "table_b", "job_key": "lob"}]
```

항목에 들어 있는 값을 `...loop.item.tbl` 처럼 바로 꺼낼 수 있으면, 회차마다 메타를 다시 조회하는 `테이블 정보 조회` 노드를 줄일 수 있습니다.

**주의**

- 노드를 복사하면 `loop.item` 이 옛날 Loop 를 가리킵니다. 새 Loop 의 item 으로 다시 고르고 컴파일합니다 [확인].
- 실행 중인 파이프라인을 모두 합친 노드 실행 수에 한도가 있습니다. 가장 작은 구성에서 6,000개입니다 [문서]. 테이블 100개 × 안쪽 노드 4개면 400개라 여유가 있습니다.
- 여러 겹으로 넣은 Loop 는 실행 화면에서 회차 수나 링크가 안 보일 수 있습니다 [문서].

## Run Pipelines job

다른 파이프라인을 Job 처럼 부릅니다. 입력과 출력은 Run DataStage job 과 비슷합니다 [문서].

- **예시**: 시스템 하나를 처리하는 하위 파이프라인을 만들고, 상위 파이프라인에서 시스템 코드만 바꿔 여러 번 부름. 시스템이 많아져도 캔버스가 복잡해지지 않음
- 하위 파이프라인도 먼저 Job 으로 만들어 두어야 고를 수 있습니다 [일반].
- 하위에서 만든 값을 상위에서 쓰려면 Set user variables 의 "파이프라인 결과로 사용" 을 켭니다 [문서].

## Wait for all results / Wait for any result

| 노드 | 다음으로 넘어가는 때 | 쓰는 곳 |
|---|---|---|
| Wait for all results | 들어오는 링크의 조건이 **모두** 맞았을 때 | 모든 시스템 적재가 끝난 뒤 다음 작업 [확인] |
| Wait for any result | **하나라도** 맞았을 때 바로 | 분기했다가 다시 모을 때. 실행되지 않은 갈래를 기다리지 않음 |

둘 다 넣을 값이 없습니다. 분기 뒤에 Wait for all results 를 쓰면 실행되지 않은 갈래 때문에 멈출 수 있습니다. 두 노드를 바꿔 쓰지 않습니다.

## Wait for file

파일이 생기거나 없어질 때까지 기다립니다 [문서].

| 항목 | 값 |
|---|---|
| Timeout | 기본 `23:59:59`. `00:00:00` 은 끝없이 기다림 |
| Wait mode | 기본은 파일이 생길 때까지. 없어질 때까지로 바꿀 수 있음 |

**예시**: 원천 담당자가 파일을 올려 주는 방식일 때 완료 표시 파일을 기다렸다가 적재. `00:00:00` 으로 두면 파일이 안 올 때 계속 돌고 있으므로 시간을 정해 둡니다.

## Set user variables

여러 노드가 같이 쓸 값을 만듭니다. 값은 식(CEL)이나 파이프라인 파라미터로 넣습니다 [문서].

- **예시**: 경로 앞부분이나 시스템 코드를 소문자로 바꾼 값을 한 번 만들어 여러 노드에서 사용
- 값이 파이프라인 전체에 하나뿐입니다. **병렬 Loop 안에서는 쓰지 않습니다.**
- 이름까지 합쳐 2KB 한도가 있습니다.

## Terminate pipeline / Terminate loop

**Terminate pipeline** 은 멈추는 방법이 네 가지입니다 [문서].

| 방법 | 돌고 있던 Job |
|---|---|
| Terminate pipeline run and all running jobs | 같이 멈춤 |
| Cancel all running jobs then terminate pipeline | 먼저 취소하고 파이프라인을 끝냄 |
| Terminate pipeline run after running jobs finish | **끝날 때까지 기다림** |
| Terminate pipeline that is run without stopping jobs | 그대로 계속 돎 |

지우고 다시 넣는 적재 도중에 멈추면 데이터가 비어 있을 수 있습니다. 우리 구조에는 세 번째가 맞습니다.

**Terminate loop** 는 Loop 안에서만 쓰고, 끝난 상태를 Complete 와 Failure 중에서 고릅니다. 돌고 있던 회차도 취소됩니다 [문서].

- **예시**: 인증이 만료돼 남은 테이블도 모두 실패할 것이 뻔할 때 Loop 를 끝냄

## 오류 정책과 Error handling

| 오류 정책 | 동작 [문서] |
|---|---|
| Fail pipeline on error | 흐름을 멈추고 오류 처리 흐름을 시작 |
| Continue pipeline on error | 가능한 만큼 계속 진행 |

- 파이프라인 전체 설정은 **기본값을 쓰는 노드에만** 적용됩니다. 노드에 따로 정한 정책이 먼저입니다 [문서].
- 우리는 Loop 안쪽 노드를 Continue 로 둡니다. 한 테이블이 실패해도 나머지를 계속 돌리기 위해서입니다.
- **Error handling** 노드는 Fail 로 멈췄을 때 실행됩니다. 안에서 `error.status`, `error.status_message`, `ds.GetErrorSource()` 로 어디서 왜 실패했는지 꺼냅니다 [문서].

**어느 것을 쓰나**

| 실패한 곳 | 처리 |
|---|---|
| Loop 안의 테이블 하나 | Continue + 실패 링크 → 실패 기록 노드 |
| MetaTable 처럼 실패하면 아무것도 못 하는 노드 | Fail + Error handling 노드에서 알림이나 기록 |

## Send email

메일을 보냅니다. 첨부 파일은 모두 합쳐 25MB 까지입니다 [문서]. 메일 서버가 먼저 설정되어 있어야 하므로 플랫폼 담당자에게 확인합니다 [일반].

## 링크 조건

| 종류 | 뜻 | 예 |
|---|---|---|
| Condition Response (조건 응답) | 앞 노드가 끝난 상태로 정함 | 완료됨, 경고가 있는 상태로 완료됨 |
| Simple condition (단순 조건) | 값 하나를 비교 | `job_key` = `lob` |
| Advanced condition (고급 조건) | 식을 직접 씀 | `목록.size() > 0` |
| Otherwise | 같은 노드에서 나간 다른 링크의 조건이 모두 안 맞을 때 | 나머지 테이블은 기본 Job 으로 |

- 상태는 Completed, Completed with warnings, Completed with errors, Failed, Canceled 다섯 가지입니다 [문서].
- 링크를 복사해도 조건은 따라오지 않습니다 [문서]. 다시 넣습니다.

## 식 (Expression Builder, CEL)

| 하려는 것 | 식 [문서] |
|---|---|
| Bash 로그 전체 | `tasks.<노드 ID>.results.standard_output` 또는 `ds.GetCommandOutput(tasks.<노드 ID>)` |
| Bash 종료 코드 | `tasks.<노드 ID>.results.return_value` |
| JSON 글자에서 값 꺼내기 | `ds.GetOutputArg(<JSON 글자>, "키")` |
| 글자 잇기 | `"앞" + 값 + "뒤"` |
| 조건에 따라 다른 값 | `a > b ? "A" : "B"` |
| 그리고 / 또는 | `&&` / `\|\|` |
| 바꾸기 / 소문자 / 시작 글자 | `값.replace("a","b")` / `값.lowerAscii()` / `값.startsWith("abc")` |
| 지금 파이프라인 ID | `ctx.pipeline.id` |

노드 ID 는 노드 속성에서 복사합니다. 화면에 보이는 이름과 다를 수 있습니다.

## 1/8 서버 재기동 뒤에 시험할 것

작은 테이블 2개로 합니다.

| 순서 | 시험 | 되면 |
|---|---|---|
| 1 | Run DataStage job 의 Job 칸에 다른 노드의 출력이나 식을 넣을 수 있는지 | 메타에 Job 을 적어 두고 노드 하나로 여러 Job 실행. [분기](../../TODOS/6_분기.md) 를 대신할 수 있음 |
| 2 | List 항목을 JSON 으로 넘기고 `loop.item.tbl` 로 꺼내지는지. 되면 목록이 2KB 를 넘을 때도 되는지 | `테이블 정보 조회` 를 회차마다 부르지 않아도 됨 |
| 3 | 2KB 가 넘는 `col_list` 를 넘기면 잘리는지, 오류가 나는지 | 한도를 늘려 달라고 요청할지 정함 |
| 4 | Loop 안의 테이블 하나를 일부러 실패시켰을 때 Loop 가 끝난 상태와 `control_break_node_id` 값 | [완료 확인](../../TODOS/5_원천별_동시_실행.md#완료-확인-설정) 의 링크 조건을 정함 |

## 참고한 IBM 문서

- [Configuring pipeline nodes](https://eu-de.dataplatform.cloud.ibm.com/docs/content/wsj/analyze-data/ml-orchestration-config.html?context=wx)
- [Pipeline components for DataStage](https://dataplatform.cloud.ibm.com/docs/content/dstage/dsnav/topics/pipeline-components.html)
- [Migrating and constructing pipeline flows for DataStage](https://ibm.com/docs/SSQNUZ_5.1.x/dstage/dsnav/topics/migrating-pipeline-flows.html)
- [Handling Pipeline errors](https://dataplatform.cloud.ibm.com/docs/content/wsj/analyze-data/ml-orchestration-errors.html?context=wx)
- [Adding conditions to the pipeline](https://dataplatform.cloud.ibm.com/docs/content/wsj/analyze-data/ml-orchestration-conditions.html?context=wx)
- [CEL expressions and limitations in DataStage](https://dataplatform.cloud.ibm.com/docs/content/dstage/dsnav/topics/cel-expressions-and-limitations.html)
- [DataStage functions in Expression Builder](https://dataplatform.cloud.ibm.com/docs/content/wsj/analyze-data/ml-orchestration-expr-builder-ds.html)
- [Known issues and limitations for Orchestration Pipelines (5.4)](https://www.ibm.com/docs/SSNFH6_5.4.x/wsj/getting-started/known-issues-pipelines.html)
