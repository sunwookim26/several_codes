"""개발용 템플릿. Langflow 에 붙여 넣을 파일은 `python tools/build.py` 가 만드는 Bronze_Validator.py"""
from langflow.custom import Component
from langflow.io import BoolInput, HandleInput, MessageTextInput, MultilineInput, Output
from langflow.schema import DataFrame
from langflow.schema.message import Message

# --- BEGIN DEV IMPORT ---
from bronzeddl.core import parse_table_text, resolve_headers, validate_rows  # noqa: F401
from langflow_component.common_template import collect_rows, header_overrides  # noqa: F401
# --- END DEV IMPORT ---


class BronzeTypeValidator(Component):
    display_name = "Bronze 데이터타입 검증"
    description = ("Bronze 설계 엑셀(테이블명·컬럼명·데이터타입·Precision·Scale)이 Presto Iceberg 타입·이름 규칙에 "
                   "맞는지 검증한다. 결과 텍스트, 문제 목록 표, 정리된 데이터(다음 DDL 컴포넌트 입력)를 낸다.")
    icon = "list-checks"
    name = "BronzeTypeValidator"

    inputs = [
        HandleInput(
            name="metadata",
            display_name="설계 엑셀",
            input_types=["DataFrame", "Data", "Message"],
            is_list=True,
            required=True,
            info="Parse File 결과. 1행 헤더: 테이블명, 컬럼명, 데이터타입, Precision, Scale",
        ),
        MessageTextInput(name="default_schema", display_name="스키마", value="",
                         info="엑셀에 Schema 열이 없을 때 쓸 스키마 (예: bronze). 비우면 생략"),
        BoolInput(name="audit_columns", display_name="공통 적재 컬럼과 겹치는지 확인", value=False,
                  info="DDL 에서 btch_id, base_dt, ld_dtm, src_sys_cd 를 붙일 때 켜기"),
        BoolInput(name="show_info", display_name="참고 항목도 표시", value=True, advanced=True),
        MultilineInput(name="header_mapping", display_name="헤더 매핑(JSON)", value="", advanced=True,
                       info='헤더 이름이 다를 때. 예) {"table": "TBL_NM", "column": "COL_NM", "type": "TYPE"}'),
    ]

    outputs = [
        Output(display_name="검증 결과", name="report", method="build_report"),
        Output(display_name="문제 목록", name="issues", method="build_issues"),
        Output(display_name="정리된 데이터", name="clean_data", method="build_clean"),
    ]

    def _validate(self):
        res = validate_rows(collect_rows(self.metadata), header_overrides(getattr(self, "header_mapping", "")),
                            default_schema=getattr(self, "default_schema", "") or "",
                            audit_columns=bool(getattr(self, "audit_columns", False)))
        self.status = res.header_error or res.summary()
        return res

    def build_report(self) -> Message:
        return Message(text=self._validate().report_text(show_info=bool(getattr(self, "show_info", True))))

    def build_issues(self) -> DataFrame:
        rows = self._validate().issue_rows()
        return DataFrame(rows if rows else [{"수준": "", "행": "", "테이블": "", "컬럼": "", "입력값": "",
                                             "내용": "문제 없음"}])

    def build_clean(self) -> DataFrame:
        rows = self._validate().clean_rows()
        return DataFrame(rows if rows else [{"테이블명": "", "컬럼명": "", "데이터타입": ""}])
