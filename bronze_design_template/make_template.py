"""Bronze 테이블 설계 엑셀 양식 생성: python make_template.py → bronze_design_template.xlsx"""
import os
from openpyxl import Workbook
from openpyxl.comments import Comment
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter
from openpyxl.worksheet.datavalidation import DataValidation

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "bronze_design_template.xlsx")
N = 1000  # 입력 가능 행 수

TYPES = ["varchar", "integer", "bigint", "decimal", "double", "real", "boolean",
         "date", "timestamp", "timestamp with time zone", "time", "varbinary"]
LOAD = ["FULL", "INCREMENTAL", "MERGE"]
PART_UNIT = ["identity", "year", "month", "day", "hour"]
YN = ["Y", "N"]

F = "Arial"
HEAD = PatternFill("solid", fgColor="1F4E78")
REQ = PatternFill("solid", fgColor="C00000")
INPUT = PatternFill("solid", fgColor="FFF2CC")
EX = Font(name=F, color="0000FF", size=10)
thin = Side(style="thin", color="BFBFBF")
BOX = Border(left=thin, right=thin, top=thin, bottom=thin)

# (헤더, 필수, 너비, 설명)
TABLE_COLS = [
    ("Schema", True, 12, "Iceberg 스키마. 예) bronze"),
    ("Table", True, 26, "테이블 물리명. 소문자·영문·숫자·_ 만"),
    ("테이블한글명", False, 22, "COMMENT 로 들어감"),
    ("적재방식", True, 14, "FULL / INCREMENTAL / MERGE"),
    ("증분기준컬럼", False, 16, "INCREMENTAL·MERGE 일 때"),
    ("파티션컬럼", False, 14, "없으면 비움"),
    ("파티션단위", False, 12, "identity / year / month / day / hour"),
    ("정렬컬럼", False, 18, "콤마 구분. 없으면 비움"),
    ("공통컬럼포함(Y/N)", True, 16, "btch_id, base_dt, ld_dtm, src_sys_cd 를 맨 뒤에 붙일지"),
    ("비고", False, 30, ""),
]
COL_COLS = [
    ("Schema", True, 12, "테이블 시트와 같은 값"),
    ("Table", True, 26, "테이블 시트와 같은 값"),
    ("No", True, 6, "컬럼 순서"),
    ("Column", True, 22, "컬럼 물리명. 소문자·영문·숫자·_ 만, 예약어 금지"),
    ("컬럼한글명", False, 20, "COMMENT 로 들어감"),
    ("Data Type", True, 22, "목록에서 선택 (Iceberg/Presto 타입)"),
    ("Precision", False, 10, "decimal 일 때 필수 (1~38)"),
    ("Scale", False, 8, "decimal 일 때 필수 (0~Precision)"),
    ("PK(Y/N)", True, 9, "MERGE 키 / 중복 점검용 (Iceberg 가 강제하지는 않음)"),
    ("Nullable(Y/N)", False, 12, "문서·점검용"),
    ("원천테이블", False, 22, "예) raw.tb_order"),
    ("원천컬럼", False, 18, ""),
    ("변환규칙", False, 30, "예) CAST(col = 1 AS boolean), TRIM, 코드 매핑 ..."),
    ("비고", False, 24, ""),
    ("확인", False, 30, "자동 계산 — 입력하지 마세요"),
]

TABLE_EX = [
    ["bronze", "brz_sales_order", "판매 주문", "MERGE", "upd_dtm", "order_dt", "month", "order_dt", "Y", "예시 행 — 지우고 사용"],
]
COL_EX = [
    ["bronze", "brz_sales_order", 1, "order_no", "주문번호", "varchar", None, None, "Y", "N", "raw.tb_order", "order_no", "TRIM", None],
    ["bronze", "brz_sales_order", 2, "order_dt", "주문일자", "date", None, None, "N", "N", "raw.tb_order", "order_dt", "CAST(order_dt AS date)", None],
    ["bronze", "brz_sales_order", 3, "order_amt", "주문금액", "decimal", 18, 2, "N", "Y", "raw.tb_order", "amt", None, None],
    ["bronze", "brz_sales_order", 4, "active_yn", "사용여부", "boolean", None, None, "N", "Y", "raw.tb_order", "active", "CAST(active = 1 AS boolean)", "원천 YORN"],
    ["bronze", "brz_sales_order", 5, "upd_dtm", "수정일시", "timestamp", None, None, "N", "Y", "raw.tb_order", "upd_dtm", None, None],
]


def header(ws, cols):
    for i, (name, req, width, desc) in enumerate(cols, 1):
        c = ws.cell(row=1, column=i, value=name)
        c.font = Font(name=F, bold=True, color="FFFFFF", size=10)
        c.fill = REQ if req else HEAD
        c.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
        c.border = BOX
        if desc:
            c.comment = Comment(("[필수] " if req else "") + desc, "template")
        ws.column_dimensions[get_column_letter(i)].width = width
    ws.row_dimensions[1].height = 30
    ws.freeze_panes = "A2"
    ws.auto_filter.ref = f"A1:{get_column_letter(len(cols))}1"


def body(ws, cols, examples, skip_fill=()):
    for r in range(2, N + 2):
        for i in range(1, len(cols) + 1):
            c = ws.cell(row=r, column=i)
            c.font = Font(name=F, size=10)
            c.border = BOX
            if i not in skip_fill:
                c.fill = INPUT
    for r, row in enumerate(examples, 2):
        for i, v in enumerate(row, 1):
            c = ws.cell(row=r, column=i, value=v)
            c.font = EX


def dv_list(ws, col, rng_ref, allow_blank=True):
    dv = DataValidation(type="list", formula1=rng_ref, allow_blank=allow_blank,
                        showErrorMessage=True, errorTitle="목록에서 선택", error="목록에 있는 값만 입력할 수 있어요")
    ws.add_data_validation(dv)
    dv.add(f"{col}2:{col}{N + 1}")


wb = Workbook()

# --- 안내 ---------------------------------------------------------------------
g = wb.active
g.title = "안내"
lines = [
    ("Bronze 테이블 설계 양식", True),
    ("", False),
    ("1. '테이블' 시트: 테이블 한 개당 한 행", False),
    ("2. '컬럼' 시트: 컬럼 한 개당 한 행 (Schema + Table 로 테이블 시트와 연결)", False),
    ("3. 빨간 헤더 = 필수, 파란 헤더 = 선택. 헤더에 마우스를 올리면 설명이 보여요", False),
    ("4. 노란 칸에 입력. 파란 글씨 행은 예시이니 지우고 사용", False),
    ("5. Data Type 은 목록에서만 선택 (Iceberg/Presto 타입). decimal 은 Precision·Scale 에 자릿수", False),
    ("6. 이름 규칙: 소문자, 영문·숫자·_ 만, 숫자로 시작 금지, 예약어(order, select, table 등) 금지", False),
    ("7. '확인' 열에 문구가 뜨면 수정 필요 (자동 계산)", False),
    ("", False),
    ("타입 참고", True),
    ("문자 → varchar (길이 없음)  /  정수 → integer 또는 bigint  /  금액·수량 → decimal(p,s)", False),
    ("예·아니요 → boolean  /  날짜 → date  /  일시 → timestamp  /  실수 → double", False),
    ("char, tinyint, smallint, datetime 은 Iceberg 에 없음", False),
]
for r, (t, b) in enumerate(lines, 1):
    c = g.cell(row=r, column=1, value=t)
    c.font = Font(name=F, bold=b, size=14 if r == 1 else 10)
g.column_dimensions["A"].width = 100

# --- 코드 (드롭다운 목록) --------------------------------------------------------
code = wb.create_sheet("코드")
for ci, (title, vals) in enumerate([("Data Type", TYPES), ("적재방식", LOAD), ("파티션단위", PART_UNIT), ("Y/N", YN)], 1):
    c = code.cell(row=1, column=ci, value=title)
    c.font = Font(name=F, bold=True, color="FFFFFF", size=10)
    c.fill = HEAD
    for r, v in enumerate(vals, 2):
        code.cell(row=r, column=ci, value=v).font = Font(name=F, size=10)
    code.column_dimensions[get_column_letter(ci)].width = 26
ref = lambda col, vals: f"'코드'!${col}$2:${col}${len(vals) + 1}"

# --- 테이블 ---------------------------------------------------------------------
t = wb.create_sheet("테이블", 1)
header(t, TABLE_COLS)
body(t, TABLE_COLS, TABLE_EX)
dv_list(t, "D", ref("B", LOAD))
dv_list(t, "G", ref("C", PART_UNIT))
dv_list(t, "I", ref("D", YN))

# --- 컬럼 -----------------------------------------------------------------------
c = wb.create_sheet("컬럼", 2)
header(c, COL_COLS)
body(c, COL_COLS, COL_EX, skip_fill=(15,))
dv_list(c, "F", ref("A", TYPES))
dv_list(c, "I", ref("D", YN))
dv_list(c, "J", ref("D", YN))
for r in range(2, N + 2):
    # 확인 열: decimal 자릿수, 이름 형식(대문자/공백), 테이블 시트 등록 여부
    checks = [
        (f'AND(F{r}="decimal",OR(G{r}="",H{r}=""))', "decimal 은 Precision·Scale 필요"),
        (f'AND(F{r}="decimal",G{r}<>"",OR(G{r}<1,G{r}>38))', "Precision 은 1~38"),
        (f'AND(F{r}="decimal",G{r}<>"",H{r}<>"",H{r}>G{r})', "Scale 이 Precision 보다 큼"),
        (f'NOT(EXACT(D{r},LOWER(D{r})))', "컬럼명은 소문자"),
        (f'ISNUMBER(SEARCH(" ",D{r}))', "컬럼명에 공백"),
        (f"COUNTIFS('테이블'!$A$2:$A${N + 1},A{r},'테이블'!$B$2:$B${N + 1},B{r})=0", "테이블 시트에 없는 테이블"),
        (f"COUNTIFS($A$2:$A${N + 1},A{r},$B$2:$B${N + 1},B{r},$D$2:$D${N + 1},D{r})>1", "컬럼명 중복"),
    ]
    expr = '""'
    for cond, msg in reversed(checks):
        expr = f'IF({cond},"{msg}",{expr})'
    c.cell(row=r, column=15, value=f'=IF(D{r}="","",{expr})')
    c.cell(row=r, column=15).font = Font(name=F, size=10, color="C00000")

wb.save(OUT)
print(OUT)
