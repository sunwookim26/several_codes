-- Azure SQL: 특정 스키마의 테이블/컬럼 메타데이터 (컬럼 1개 = 1행)
-- 용도: Azure SQL에 저장된 Veeva Vault 데이터의 타입 확인 → Iceberg DDL 생성
--       Table = Veeva object명, Column = Veeva field명
-- 헤더명은 type_converting 변환기가 인식하는 이름에 맞춤
-- 맨 아래 WHERE 절의 'dbo'를 원하는 스키마명으로 바꿔서 실행

SELECT t.name  AS [Table],
       c.name  AS [Column],
       ty.name AS [Data Type],
       CASE
           WHEN ty.name IN ('char', 'varchar', 'nchar', 'nvarchar', 'binary', 'varbinary')
                AND c.max_length = -1 THEN 'MAX'
           WHEN ty.name IN ('nchar', 'nvarchar')
                THEN CAST(c.max_length / 2 AS varchar(10))   -- 바이트 → 글자 수
           WHEN ty.name IN ('char', 'varchar', 'binary', 'varbinary')
                THEN CAST(c.max_length AS varchar(10))
       END     AS [Max Length],
       CASE WHEN ty.name IN ('decimal', 'numeric') THEN c.precision END
               AS [Precision],
       CASE WHEN ty.name IN ('decimal', 'numeric', 'datetime2', 'datetimeoffset', 'time') THEN c.scale END
               AS [Scale],
       CASE WHEN c.is_nullable = 1 THEN 'Y' ELSE 'N' END
               AS [Nullable(Y/N)]                            -- N = NOT NULL
FROM sys.tables t
JOIN sys.schemas s
  ON s.schema_id = t.schema_id
JOIN sys.columns c
  ON c.object_id = t.object_id
JOIN sys.types ty
  ON ty.user_type_id = c.user_type_id
WHERE s.name = 'dbo'              -- 스키마명 변경
  AND c.name NOT IN (             -- 컬럼명이 완전히 일치하면 제외 (추가 시 콤마로 이어서)
      'ETL_CREATE_DATE',
      'ETL_UPDATE_DATE'
  )
  -- AND t.name = '테이블명'      -- 특정 테이블만 볼 때 주석 해제
ORDER BY t.name, c.column_id;
