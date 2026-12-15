# Bronze 데이터타입 검증 · Iceberg DDL 생성 (Langflow)

> **받을 파일 2개** (GitHub 에서 파일 열기 → Download raw file)
> - [`langflow_component/Bronze_Validator.py`](langflow_component/Bronze_Validator.py) — 데이터타입·이름 검증
> - [`langflow_component/Bronze_DDL.py`](langflow_component/Bronze_DDL.py) — Iceberg(Presto) DDL 생성
>
> 각각 Langflow **Custom Component** 를 추가하고 Code 창 내용을 지운 뒤 통째로 붙여 넣고 **Check & Save**.
> 표준 라이브러리만 사용합니다.

## 플로우

```
[Parse File] ──▶ [Bronze 데이터타입 검증] ──(정리된 데이터)──▶ [Bronze Iceberg DDL] ──(DDL)──▶ [Chat Output]
                         ├─(검증 결과)──▶ [Chat Output]            └─(생성 결과)
                         └─(문제 목록)
```

- DDL 컴포넌트도 안에서 같은 검증을 다시 하므로 Parse File 에 바로 연결해도 됩니다.
- 오류가 있으면 아예 멈추게 하려면 검증 컴포넌트의 **오류 N건 이상이면 중단** 을 `1` 로 (아래 옵션 참고).
- 입력은 DataFrame / Data / Message(CSV·TSV·마크다운 표 텍스트) 모두 받습니다.

## 엑셀 형식

1행 헤더, 컬럼 한 개당 한 행. 헤더는 공백·`_`·대소문자를 무시하고 아래 이름 중 하나면 인식합니다.

| 항목 | 필수 | 인식하는 헤더 |
|---|---|---|
| 테이블명 | ✔ | 테이블명, 테이블, Table, table_name |
| 컬럼명 | ✔ | 컬럼명, 컬럼, Column, column_name |
| 데이터타입 | ✔ | 데이터타입, 타입, Data Type, type |
| Precision | | Precision, 정밀도, 자릿수 |
| Scale | | Scale, 소수점, 소수자릿수 |
| Schema | | Schema, 스키마 (없으면 옵션의 스키마, 또는 테이블명에 `bronze.tbl` 로 적어도 됨) |
| 컬럼한글명 | | 컬럼한글명, 논리명, Comment → 컬럼 COMMENT |
| 테이블한글명 | | 테이블한글명, 테이블논리명 → 테이블 COMMENT |
| PK | | PK, PK(Y/N) → DDL 위에 참고 주석 |

다른 헤더 이름이면 고급 옵션 **헤더 매핑(JSON)**: `{"table": "TBL_NM", "column": "COL_NM", "type": "TYPE"}`

## 검증 내용

**오류** — 해당 컬럼(기본: 테이블 전체)을 DDL 에서 제외

| 구분 | 내용 |
|---|---|
| 타입 | Presto 표기가 아니거나 Iceberg 에 없는 타입 + 바꿀 타입 안내: `string`/`char`/`nvarchar`/`text` → varchar, `tinyint`/`smallint` → integer, `float` → real/double, `number`/`numeric` → decimal, `datetime` → timestamp, `bool` → boolean, `blob` → varbinary, `json` → varchar 등 |
| | 모르는 타입, `bigint(20)` 처럼 괄호를 받지 않는 타입에 괄호 |
| decimal | Precision 없음, Precision 1~38 밖, Scale 0~Precision 밖, Precision/Scale 이 정수가 아님 |
| 이름 | 한글·공백·특수문자, 숫자로 시작, Presto 예약어(`order`, `select`, `table` …) |
| 중복 | 같은 테이블 안의 컬럼명 중복(대소문자 무시), 공통 적재 컬럼과 겹침(옵션 켰을 때) |
| 누락 | 테이블명/컬럼명/데이터타입 빈칸, 필수 헤더 없음 |

**경고** — 자동으로 고쳐서 DDL 생성

| 입력 | 생성 |
|---|---|
| `varchar(20)` | `varchar` (Iceberg 문자열은 길이 없음) |
| `timestamp(6)` | `timestamp` (마이크로초 고정) |
| 대문자 이름 `Order_Dt` | `order_dt` |
| `decimal(10,2)` 인데 Precision/Scale 열은 12,2 | 데이터타입 값 `decimal(10,2)` |
| PK 컬럼이 real/double | 그대로 (비교·MERGE 오차 주의) |
| 같은 테이블명이 대소문자만 다르게 섞임, 테이블한글명이 행마다 다름 | 하나로 생성 |

**참고** — `int` → `integer` 표기 통일, decimal Scale 빈칸 → 0, varchar 등에 Precision 이 적혀 있으면 무시,
`time`/`timestamp with time zone`/`uuid` 는 Presto 버전 지원 확인, 복합 타입(`array(...)` 등)

## 옵션

| 컴포넌트 | 옵션 | 설명 |
|---|---|---|
| 검증 | 스키마 | 엑셀에 Schema 가 없을 때 |
| | 공통 적재 컬럼과 겹치는지 확인 | DDL 에서 공통 적재 컬럼을 붙일 때 켜기 |
| | 오류 N건 이상이면 중단 | 기본 `0`(중단 안 함). `1` 이면 오류가 1건이라도 있을 때 검증 노드가 에러로 멈추고 뒤의 DDL 노드는 실행되지 않음. 에러 메시지에 요약과 오류 앞 10건 표시 |
| DDL | 카탈로그 / 스키마 | 예) `iceberg_data` / `bronze` |
| | 오류 있는 테이블은 제외 | 기본 켜짐. 끄면 오류 컬럼만 빼고 생성 (`-- 주의:` 주석) |
| | 공통 적재 컬럼 추가 | 맨 뒤에 `btch_id varchar, base_dt date, ld_dtm timestamp, src_sys_cd varchar` (기본 꺼짐) |
| | (고급) 컬럼한글명 COMMENT, IF NOT EXISTS, 파일 포맷, 추가 테이블 속성 | 속성 예) `format_version=2`, `partitioning=ARRAY['month(order_dt)']` |

## 결과 예

```
❌ 테이블 2개 / 컬럼 5개 검증 · 오류 1 · 경고 2 · 참고 0 · 오류 있는 테이블 1개

[오류] 1건
- 6행 bronze.brz_cust.grade: 'smallint': Presto Iceberg 타입이 아님 → integer

[경고] 2건
- 4행 bronze.brz_order.Order_Dt: 컬럼명 'Order_Dt' 에 대문자 → 소문자 'order_dt' 로 생성
- 4행 bronze.brz_order.Order_Dt: timestamp(6): Iceberg timestamp 는 마이크로초 고정 → timestamp 로 생성
```

```sql
CREATE TABLE IF NOT EXISTS iceberg_data.bronze.brz_order (
    order_no varchar,
    amt decimal(18,2),
    order_dt timestamp
)
WITH (
    format = 'PARQUET'
);
```

## 개발

```
bronzeddl/core.py                   검증 + DDL 로직 (표준 라이브러리)
langflow_component/*_template.py    컴포넌트 클래스 (개발용)
langflow_component/Bronze_*.py      Langflow 에 붙여 넣는 파일 (자동 생성)
tools/build.py                      생성: python tools/build.py   확인: --check
tests/test_bronze.py                python -m unittest discover -s tests
```

양식: [`../bronze_design_template`](../bronze_design_template) 의 엑셀(컬럼 시트)도 그대로 읽습니다.
