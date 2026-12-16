-- Azure SQL: 특정 스키마의 테이블 목록 + 컬럼 메타데이터 (컬럼 1개 = 1행)
-- 맨 아래 WHERE 절의 'dbo'를 원하는 스키마명으로 바꿔서 실행
-- row_cnt는 근사치이며, 조회 권한이 있는 테이블만 나옴

SELECT s.name                            AS schema_name,
       t.name                            AS table_name,
       REPLACE(REPLACE(CAST(tep.value AS nvarchar(4000)), CHAR(13), ' '), CHAR(10), ' ')
                                         AS table_description,
       rc.row_cnt,
       c.column_id                       AS column_no,
       c.name                            AS column_name,
       REPLACE(REPLACE(CAST(cep.value AS nvarchar(4000)), CHAR(13), ' '), CHAR(10), ' ')
                                         AS column_description,
       ty.name                           AS data_type,
       CASE
           WHEN ty.name IN ('char', 'varchar', 'nchar', 'nvarchar', 'binary', 'varbinary')
                AND c.max_length = -1    THEN 'MAX'
           WHEN ty.name IN ('nchar', 'nvarchar')
                                         THEN CAST(c.max_length / 2 AS varchar(10))
           WHEN ty.name IN ('char', 'varchar', 'binary', 'varbinary')
                                         THEN CAST(c.max_length AS varchar(10))
       END                               AS char_length,
       CASE WHEN ty.name IN ('decimal', 'numeric') THEN c.precision END
                                         AS num_precision,
       CASE WHEN ty.name IN ('decimal', 'numeric', 'datetime2', 'datetimeoffset', 'time') THEN c.scale END
                                         AS num_scale,
       CASE WHEN c.is_nullable = 1 THEN 'Y' ELSE 'N' END
                                         AS nullable_yn,
       CASE WHEN pk.column_id IS NOT NULL THEN 'Y' ELSE 'N' END
                                         AS pk_yn,
       pk.key_ordinal                    AS pk_order,
       CASE WHEN c.is_identity = 1 THEN 'Y' ELSE 'N' END
                                         AS identity_yn,
       REPLACE(REPLACE(dc.definition, CHAR(13), ' '), CHAR(10), ' ')
                                         AS default_value,
       t.create_date                     AS table_created_at,
       t.modify_date                     AS table_modified_at
FROM sys.tables t
JOIN sys.schemas s
  ON s.schema_id = t.schema_id
JOIN sys.columns c
  ON c.object_id = t.object_id
JOIN sys.types ty
  ON ty.user_type_id = c.user_type_id
LEFT JOIN (
    SELECT p.object_id, SUM(p.rows) AS row_cnt
    FROM sys.partitions p
    WHERE p.index_id IN (0, 1)
    GROUP BY p.object_id
) rc
  ON rc.object_id = t.object_id
LEFT JOIN (
    SELECT ic.object_id, ic.column_id, ic.key_ordinal
    FROM sys.indexes i
    JOIN sys.index_columns ic
      ON ic.object_id = i.object_id
     AND ic.index_id = i.index_id
    WHERE i.is_primary_key = 1
      AND ic.key_ordinal > 0
) pk
  ON pk.object_id = c.object_id
 AND pk.column_id = c.column_id
LEFT JOIN sys.default_constraints dc
  ON dc.object_id = c.default_object_id
LEFT JOIN sys.extended_properties tep
  ON tep.class = 1
 AND tep.major_id = t.object_id
 AND tep.minor_id = 0
 AND tep.name = 'MS_Description'
LEFT JOIN sys.extended_properties cep
  ON cep.class = 1
 AND cep.major_id = c.object_id
 AND cep.minor_id = c.column_id
 AND cep.name = 'MS_Description'
WHERE s.name = 'dbo'              -- 스키마명 변경
  -- AND t.name = '테이블명'      -- 특정 테이블만 볼 때 주석 해제
ORDER BY t.name, c.column_id;
