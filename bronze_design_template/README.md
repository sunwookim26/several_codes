# Bronze 테이블 설계 양식

Bronze 존 모델링팀에 전달할 엑셀 양식입니다. 이 양식으로 받으면 Langflow 에서 Iceberg DDL 을 자동 생성할 수 있습니다.

- 다운로드: [`bronze_design_template.xlsx`](bronze_design_template.xlsx) (GitHub 에서 파일 → Download raw file)
- 다시 만들기: `python make_template.py` (openpyxl 필요)

## 시트 구성

| 시트 | 내용 |
|---|---|
| 안내 | 작성 규칙, 타입 참고 |
| 테이블 | 테이블 한 개당 한 행 — 스키마, 테이블명, 한글명, 적재방식, 증분기준컬럼, 파티션, 정렬, 공통컬럼포함 |
| 컬럼 | 컬럼 한 개당 한 행 — 순서, 컬럼명, 한글명, Data Type, Precision, Scale, PK, Nullable, 원천 매핑, 변환규칙 |
| 코드 | 드롭다운 목록 (Data Type, 적재방식, 파티션단위, Y/N) |

- 빨간 헤더 = 필수, 파란 헤더 = 선택. 헤더 메모에 설명이 있습니다.
- `Data Type` 은 Iceberg/Presto 타입 목록에서만 선택합니다. decimal 자릿수는 Precision·Scale 열에 적습니다.
- 컬럼 시트의 `확인` 열이 자동으로 점검합니다: decimal 자릿수 누락·범위, 대문자·공백 컬럼명, 테이블 시트에 없는 테이블, 컬럼명 중복.
- 파란 글씨 행은 예시입니다.

헤더 이름(`Schema`, `Table`, `Column`, `Data Type`, `Precision`, `Scale`, `PK(Y/N)`, `Nullable(Y/N)`)은
type_converting 변환기와 같게 맞춰 두었습니다.

## 타입: Presto 로 적고, Iceberg 에는 자동 변환

양식의 `Data Type` 은 **Presto SQL 타입**입니다. Presto Iceberg 커넥터로 `CREATE TABLE` 을 실행하면
Iceberg 메타데이터에는 아래처럼 Iceberg 타입으로 자동 저장됩니다. 직접 바꿀 필요는 없습니다.

| Presto (양식에 적는 값) | Iceberg 저장 타입 |
|---|---|
| `varchar` | `string` |
| `integer` | `int` |
| `bigint` | `long` |
| `real` | `float` |
| `double` | `double` |
| `decimal(p,s)` | `decimal(p,s)` |
| `boolean` | `boolean` |
| `date` | `date` |
| `timestamp` | `timestamp` (타임존 없음) |
| `timestamp with time zone` | `timestamptz` |
| `time` | `time` |
| `varbinary` | `binary` |

- 같은 테이블이 Presto 에서는 `varchar`, Spark 에서는 `string` 으로 보입니다. 이름만 다르고 같은 타입입니다.
- Iceberg `string` 에는 길이가 없으므로 `varchar(20)` 처럼 길이를 붙이지 않습니다 (버전에 따라 무시되거나 오류).
- `char`, `tinyint`, `smallint`, `datetime` 은 Iceberg 에 없습니다 → 각각 `varchar`, `integer`, `integer`, `timestamp`.
