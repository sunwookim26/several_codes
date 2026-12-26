# 12/27 할 일: 원천 테이블 조사

목표: LIMS1, LIMS2, EAM 의 **건수**와 **테이블별 컬럼 정보**를 모아, 매일 전체를 받을지 바뀐 것만 받을지 나눠 봅니다.

기존 적재 프로젝트를 건드리지 않도록 **조사용 프로젝트를 따로 만들어** 진행합니다. SQL 은 [source_survey](../source_survey) 폴더의 것을 씁니다.

```
0. 프로젝트 · 연결 준비
1. 저장 테이블 만들기 (DBeaver)
2. LIMS1 건수  →  3. LIMS1 컬럼 정보      ← 여기까지 되는지 먼저 확인
4. LIMS2 건수 · 컬럼 정보 (복사)
5. EAM 건수 · 컬럼 정보
6. 결과 보기 · 분류 (DBeaver)
```

---

## 0. 프로젝트 · 연결 준비

### 0-1. 새 프로젝트

- [ ] 탐색 메뉴 → 프로젝트 → 모든 프로젝트 → **새 프로젝트** → **빈 프로젝트 작성**
- [ ] 이름 예시: `raw_source_survey`
- [ ] 새 프로젝트에서 새 자산을 누르고 DataStage 가 보이는지 확인

새 프로젝트 버튼이 없거나 DataStage 가 안 보이면 권한 문제이므로 플랫폼 담당자에게 요청합니다. 기다리는 동안은 기존 프로젝트에서 이름 앞에 `survey_` 를 붙여 만들어도 됩니다.

### 0-2. 연결 4개 가져오기

연결 자산은 프로젝트마다 따로 있으므로 LIMS1, LIMS2, EAM, Presto 연결이 새 프로젝트에도 필요합니다. 둘 중 편한 방법으로 합니다.

**방법 A. 기존 Flow 를 내보내서 가져오기** (연결 정보를 다시 입력하지 않아도 됨)

- [ ] 기존 프로젝트에서 LIMS1, LIMS2, EAM 적재 Flow 를 ZIP 으로 다운로드. 의존 항목(연결)이 함께 들어감
- [ ] 새 프로젝트 → 새 자산 → DataStage → ZIP 파일로 가져오기
- [ ] 자산 목록에 연결 4개가 생겼는지 확인
- [ ] **함께 들어온 적재 Flow 는 삭제** (연결은 남김). 실수로 실행하면 RAW 테이블을 지우고 다시 적재함

> ZIP 안에 접속 계정과 비밀번호가 들어 있을 수 있습니다. GitHub, 메일, 메신저에 올리지 말고 가져온 뒤 PC 에서 지웁니다.

**방법 B. 직접 만들기**

- [ ] 새 자산 → 연결 → 기존 프로젝트의 연결과 같은 값으로 4개 생성 (SSL 인증서 포함)

**공통 확인**

- [ ] 연결 4개 모두 **연결 테스트** 성공. 실패하면 비밀번호나 인증서가 빠진 것이므로 다시 입력

---

## 1. 저장 테이블 만들기 (DBeaver)

- [ ] [0_임시테이블.sql](../source_survey/0_임시테이블.sql) 을 통째로 붙여 넣고 스크립트 실행 (Alt+X)
- [ ] 마지막 확인 쿼리에서 4행이 나오는지 확인

Presto 테이블은 프로젝트와 상관없이 공용입니다. 이미 있던 `src_row_count` 와 그 안의 LIMS1 건수는 그대로 남아 있고, 2번을 실행하면 새 결과로 바뀝니다.

---

## 2. LIMS1 건수 (`survey_count_lims1`)

```
LIMS1 커넥터 → Presto
```

- [ ] 새 자산 → DataStage → Flow 생성
- [ ] Flow 파라미터 `{#}` 에 `p_sys` (String) 추가, 기본값 `lims1`
- [ ] LIMS1 커넥터

  | 항목 | 값 |
  |---|---|
  | SELECT 문 | [1_LIMS_MSSQL.md](../source_survey/1_LIMS_MSSQL.md) 의 ① |
  | RCP | 켬 |
  | Execution mode | **Sequential** |
  | 행 한계 | 비움 |

- [ ] Presto

  | 항목 | 값 |
  |---|---|
  | Write mode / Table action | Ingest / Append |
  | 테이블 | `raw_struct.temp.src_row_count` |
  | 이전 SQL | `DELETE FROM raw_struct.temp.src_row_count WHERE src_sys_cd = '#p_sys#'` |

- [ ] 저장 → 컴파일 → Job 생성 → Job 설정에서 경고 한도 **제한 없음** → 실행
- [ ] DBeaver 에서 확인. LIMS1 은 지난번에 2,333개였으므로 비슷하게 나와야 함

  ```sql
  SELECT src_sys_cd, count(*) AS tbl_cnt, sum(cnt) AS total_rows
  FROM raw_struct.temp.src_row_count
  WHERE cnt >= 0
  GROUP BY src_sys_cd;
  ```

## 3. LIMS1 컬럼 정보 (`survey_col_lims1`)

2번 Flow 를 복사해서 세 곳만 바꿉니다.

- [ ] SELECT 문 → [1_LIMS_MSSQL.md](../source_survey/1_LIMS_MSSQL.md) 의 ②
- [ ] Presto 테이블 → `raw_struct.temp.src_col_info`
- [ ] 이전 SQL → `DELETE FROM raw_struct.temp.src_col_info WHERE src_sys_cd = '#p_sys#'`
- [ ] 컴파일 → Job 생성 → 경고 한도 제한 없음 → 실행
- [ ] DBeaver 에서 아는 테이블 하나로 확인

  ```sql
  SELECT col_no, col_name, data_type, max_len, nullable_yn, pk_no, idx_yn
  FROM raw_struct.temp.src_col_info
  WHERE src_sys_cd = 'lims1' AND lower(tbl) = 'ordtask'
  ORDER BY col_no;
  ```

**여기까지 되면 나머지는 복사입니다. 안 되면 다음으로 넘어가지 말고 먼저 해결합니다.**

---

## 4. LIMS2

- [ ] `survey_count_lims1` 복사 → `survey_count_lims2`
- [ ] `survey_col_lims1` 복사 → `survey_col_lims2`
- [ ] 두 Flow 모두 **연결**을 LIMS2 로, **`p_sys` 기본값**을 `lims2` 로 변경
- [ ] 컴파일 → Job 생성 → 경고 한도 제한 없음 → 실행
- [ ] 2번 확인 쿼리에서 `lims1` 숫자가 **그대로**이고 `lims2` 가 새로 생겼는지 확인

`p_sys` 를 `lims1` 로 둔 채 실행하면 LIMS1 결과가 지워지고 LIMS2 값이 들어갑니다. 그랬다면 `p_sys` 를 고쳐 LIMS2 를 실행하고, LIMS1 도 다시 실행합니다.

## 5. EAM

원천 커넥터가 Db2 라서 새로 만듭니다. Presto 노드 설정은 2번, 3번과 같습니다.

- [ ] `survey_count_eam`: SELECT 는 [2_EAM_Db2.md](../source_survey/2_EAM_Db2.md) 의 ①, `p_sys` 기본값 `eam`
- [ ] `survey_col_eam`: 위를 복사 → SELECT 는 ②, Presto 테이블과 이전 SQL 은 `src_col_info`
- [ ] SELECT 안의 `원천스키마` 를 실제 스키마 이름(대문자)으로 변경
- [ ] Db2 커넥터: Generate SQL 끔, RCP 켬, Sequential, Partitioned reads 끔
- [ ] 실행 후 확인. `cnt` 가 `-1` 인 테이블은 통계가 없는 것
- [ ] (선택) Maximo PK: 같은 문서의 ③

---

## 6. 결과 보기 · 분류 (DBeaver)

[3_조회_분류.md](../source_survey/3_조회_분류.md) 를 위에서부터 실행합니다.

- [ ] 1번: 적재 대상인데 원천에서 못 찾은 테이블 → 0행이 정상
- [ ] 6번: 분류 결과 만들기
- [ ] 7번: 요약 보기, 담당자에게 물어볼 목록 내려받기

결과를 적어 둡니다.

| 시스템 | 적재 대상 | 전체 | 증분 후보 | 협의 | 확인 | 긴 컬럼 있음 |
|---|---|---|---|---|---|---|
| LIMS1 | | | | | | |
| LIMS2 | | | | | | |
| EAM | | | | | | |

---

## 오늘 하지 않는 것

- `TOP 100` 을 뺀 전체 적재, 분할 읽기 시험. 휴일에는 운영 DB 의 백업이나 배치가 돌 수 있고 대응할 담당자가 없음 → 평일에 협의 후 [4_분할읽기.md](../datastage_todos/4_분할읽기.md)
- 테이블마다 `COUNT(*)` 실행
- 메타 테이블 변경. 적재 방식은 담당자 확인 후에 넣음

## 월요일에 물어볼 것

1. 증분 후보: 수정일시 컬럼이 **수정할 때마다 항상** 바뀌는지
2. 원천에서 행을 **실제로 삭제**하는 테이블이 있는지
3. 키가 없는 테이블의 실제 키
4. 매일 전체를 받는 테이블을 며칠 치 보관할지
5. 전체 적재를 시험해도 되는 시간대

## 막혔을 때

| 증상 | 확인할 것 |
|---|---|
| 연결 테스트 실패 | 비밀번호, SSL 인증서 다시 입력. 기존 프로젝트의 같은 연결은 되는지 |
| 건수가 두 줄로 나뉘거나 절반만 나옴 | 원천 커넥터 Execution mode 가 Sequential 인지. 로그의 SQL 에 `checksum` 이 없어야 함 |
| 0건 | `p_sys` 기본값, EAM 은 `원천스키마` 를 대문자 실제 값으로 바꿨는지 |
| Presto 노드에서 컬럼 오류 | SELECT ①, ② 와 저장 테이블이 서로 맞는지 (① `src_row_count`, ② `src_col_info`) |
| 경고 100개로 중단 | Job 설정의 경고 한도를 제한 없음으로 |
| 일부 테이블이 안 나옴 | 그 테이블의 조회 권한 |
