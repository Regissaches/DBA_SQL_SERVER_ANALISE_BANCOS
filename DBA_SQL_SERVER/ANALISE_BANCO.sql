/*==============================================================
  CHECKLIST DE SAÚDE DOS BANCOS — SQL SERVER
  Compatível com SQL Server 2016 ou superior
  Autor: Rotina DBA
==============================================================*/

SET NOCOUNT ON;

/*--------------------------------------------------------------
  1. Informações da instância
--------------------------------------------------------------*/
SELECT
    @@SERVERNAME AS Servidor,
    SERVERPROPERTY('InstanceName') AS Instancia,
    SERVERPROPERTY('ProductVersion') AS Versao,
    SERVERPROPERTY('ProductLevel') AS Nivel,
    SERVERPROPERTY('Edition') AS Edicao,
    SERVERPROPERTY('IsClustered') AS Clusterizado,
    SERVERPROPERTY('IsHadrEnabled') AS AlwaysOn_Habilitado,
    GETDATE() AS DataVerificacao;


/*--------------------------------------------------------------
  2. Status dos bancos de dados
--------------------------------------------------------------*/
SELECT
    d.database_id,
    d.name AS BancoDados,
    d.state_desc AS StatusBanco,
    d.user_access_desc AS TipoAcesso,
    d.recovery_model_desc AS ModeloRecuperacao,
    d.compatibility_level AS Compatibilidade,
    d.page_verify_option_desc AS VerificacaoPagina,
    d.is_read_only AS SomenteLeitura,
    d.is_auto_close_on AS AutoClose,
    d.is_auto_shrink_on AS AutoShrink,
    SUSER_SNAME(d.owner_sid) AS Proprietario,
    d.create_date AS DataCriacao
FROM sys.databases AS d
ORDER BY
    CASE WHEN d.state_desc <> 'ONLINE' THEN 0 ELSE 1 END,
    d.name;


/*--------------------------------------------------------------
  3. Alertas de configuração
--------------------------------------------------------------*/
SELECT
    d.name AS BancoDados,
    CASE
        WHEN d.state_desc <> 'ONLINE'
            THEN CONCAT('CRÍTICO: banco está ', d.state_desc)
        WHEN SUSER_SNAME(d.owner_sid) IS NULL
            THEN 'ALERTA: proprietário do banco não existe'
        WHEN d.page_verify_option_desc <> 'CHECKSUM'
            THEN 'ALERTA: PAGE_VERIFY não está como CHECKSUM'
        WHEN d.is_auto_close_on = 1
            THEN 'ALERTA: AUTO_CLOSE está habilitado'
        WHEN d.is_auto_shrink_on = 1
            THEN 'ALERTA: AUTO_SHRINK está habilitado'
        ELSE 'OK'
    END AS Diagnostico
FROM sys.databases AS d
ORDER BY
    CASE
        WHEN d.state_desc <> 'ONLINE' THEN 1
        WHEN SUSER_SNAME(d.owner_sid) IS NULL THEN 2
        WHEN d.page_verify_option_desc <> 'CHECKSUM' THEN 3
        WHEN d.is_auto_close_on = 1 THEN 4
        WHEN d.is_auto_shrink_on = 1 THEN 5
        ELSE 6
    END,
    d.name;


/*--------------------------------------------------------------
  4. Tamanho dos arquivos por banco
--------------------------------------------------------------*/
SELECT
    DB_NAME(mf.database_id) AS BancoDados,
    mf.type_desc AS TipoArquivo,
    mf.name AS NomeLogico,
    mf.physical_name AS CaminhoFisico,
    CAST(mf.size * 8.0 / 1024 AS DECIMAL(18,2)) AS TamanhoMB,
    CASE
        WHEN mf.max_size = -1 THEN 'Ilimitado'
        ELSE CAST(
            CAST(mf.max_size * 8.0 / 1024 AS DECIMAL(18,2))
            AS VARCHAR(30)
        )
    END AS TamanhoMaximoMB,
    CASE
        WHEN mf.is_percent_growth = 1
            THEN CONCAT(mf.growth, '%')
        ELSE CONCAT(
            CAST(mf.growth * 8.0 / 1024 AS DECIMAL(18,2)),
            ' MB'
        )
    END AS Crescimento
FROM sys.master_files AS mf
ORDER BY
    DB_NAME(mf.database_id),
    mf.type_desc;


/*--------------------------------------------------------------
  5. Tamanho total de cada banco
--------------------------------------------------------------*/
SELECT
    DB_NAME(mf.database_id) AS BancoDados,
    CAST(
        SUM(CASE WHEN mf.type = 0 THEN mf.size ELSE 0 END)
        * 8.0 / 1024
        AS DECIMAL(18,2)
    ) AS DadosMB,
    CAST(
        SUM(CASE WHEN mf.type = 1 THEN mf.size ELSE 0 END)
        * 8.0 / 1024
        AS DECIMAL(18,2)
    ) AS LogMB,
    CAST(
        SUM(mf.size) * 8.0 / 1024
        AS DECIMAL(18,2)
    ) AS TotalMB
FROM sys.master_files AS mf
GROUP BY mf.database_id
ORDER BY TotalMB DESC;


/*--------------------------------------------------------------
  6. Últimos backups dos bancos
--------------------------------------------------------------*/
;WITH UltimosBackups AS
(
    SELECT
        bs.database_name,
        bs.type,
        bs.backup_finish_date,
        bs.backup_size,
        ROW_NUMBER() OVER
        (
            PARTITION BY bs.database_name, bs.type
            ORDER BY bs.backup_finish_date DESC
        ) AS NumeroLinha
    FROM msdb.dbo.backupset AS bs
)
SELECT
    d.name AS BancoDados,

    MAX(CASE
        WHEN ub.type = 'D' AND ub.NumeroLinha = 1
        THEN ub.backup_finish_date
    END) AS UltimoBackupFull,

    MAX(CASE
        WHEN ub.type = 'I' AND ub.NumeroLinha = 1
        THEN ub.backup_finish_date
    END) AS UltimoBackupDiferencial,

    MAX(CASE
        WHEN ub.type = 'L' AND ub.NumeroLinha = 1
        THEN ub.backup_finish_date
    END) AS UltimoBackupLog,

    DATEDIFF
    (
        HOUR,
        MAX(CASE
            WHEN ub.type = 'D' AND ub.NumeroLinha = 1
            THEN ub.backup_finish_date
        END),
        GETDATE()
    ) AS HorasSemBackupFull,

    CASE
        WHEN MAX(CASE
            WHEN ub.type = 'D' AND ub.NumeroLinha = 1
            THEN ub.backup_finish_date
        END) IS NULL
            THEN 'CRÍTICO: sem histórico de backup FULL'

        WHEN DATEDIFF
        (
            HOUR,
            MAX(CASE
                WHEN ub.type = 'D' AND ub.NumeroLinha = 1
                THEN ub.backup_finish_date
            END),
            GETDATE()
        ) > 24
            THEN 'ALERTA: backup FULL com mais de 24 horas'

        ELSE 'OK'
    END AS SituacaoBackup
FROM sys.databases AS d
LEFT JOIN UltimosBackups AS ub
    ON ub.database_name = d.name
WHERE d.database_id > 4
GROUP BY d.name
ORDER BY d.name;


/*--------------------------------------------------------------
  7. Último DBCC CHECKDB conhecido

  Observação:
  O resultado depende da disponibilidade das informações
  internas da página de boot de cada banco.
--------------------------------------------------------------*/
IF OBJECT_ID('tempdb..#ResultadoCheckDB') IS NOT NULL
    DROP TABLE #ResultadoCheckDB;

CREATE TABLE #ResultadoCheckDB
(
    BancoDados SYSNAME,
    UltimoCheckDB DATETIME NULL,
    Situacao VARCHAR(100)
);

DECLARE
    @Banco SYSNAME,
    @Comando NVARCHAR(MAX);

DECLARE cursor_bancos CURSOR LOCAL FAST_FORWARD FOR
SELECT name
FROM sys.databases
WHERE state_desc = 'ONLINE'
  AND database_id > 4;

OPEN cursor_bancos;
FETCH NEXT FROM cursor_bancos INTO @Banco;

WHILE @@FETCH_STATUS = 0
BEGIN
    SET @Comando = N'
    USE ' + QUOTENAME(@Banco) + N';

    INSERT INTO #ResultadoCheckDB
    (
        BancoDados,
        UltimoCheckDB,
        Situacao
    )
    SELECT
        DB_NAME(),
        TRY_CONVERT
        (
            DATETIME,
            MAX
            (
                CASE
                    WHEN Field = ''dbi_dbccLastKnownGood''
                    THEN Value
                END
            )
        ),
        CASE
            WHEN MAX
            (
                CASE
                    WHEN Field = ''dbi_dbccLastKnownGood''
                    THEN TRY_CONVERT(DATETIME, Value)
                END
            ) IS NULL
                THEN ''ALERTA: sem histórico de CHECKDB''
            WHEN DATEDIFF
            (
                DAY,
                MAX
                (
                    CASE
                        WHEN Field = ''dbi_dbccLastKnownGood''
                        THEN TRY_CONVERT(DATETIME, Value)
                    END
                ),
                GETDATE()
            ) > 7
                THEN ''ALERTA: CHECKDB com mais de 7 dias''
            ELSE ''OK''
        END
    FROM sys.dm_db_page_info
    (
        DB_ID(),
        1,
        9,
        ''DETAILED''
    );';

    BEGIN TRY
        EXEC sys.sp_executesql @Comando;
    END TRY
    BEGIN CATCH
        INSERT INTO #ResultadoCheckDB
        VALUES
        (
            @Banco,
            NULL,
            CONCAT('Não foi possível consultar: ', ERROR_MESSAGE())
        );
    END CATCH;

    FETCH NEXT FROM cursor_bancos INTO @Banco;
END;

CLOSE cursor_bancos;
DEALLOCATE cursor_bancos;

SELECT
    BancoDados,
    UltimoCheckDB,
    DATEDIFF(DAY, UltimoCheckDB, GETDATE()) AS DiasSemCheckDB,
    Situacao
FROM #ResultadoCheckDB
ORDER BY BancoDados;


/*--------------------------------------------------------------
  8. Erros de corrupção registrados no SQL Server
--------------------------------------------------------------*/
SELECT
    DB_NAME(s.database_id) AS BancoDados,
    s.database_id,
    s.file_id,
    s.page_id,
    s.event_type,
    s.error_count,
    s.last_update_date
FROM msdb.dbo.suspect_pages AS s
ORDER BY s.last_update_date DESC;


/*--------------------------------------------------------------
  9. Bancos com transações abertas
--------------------------------------------------------------*/
DBCC OPENTRAN WITH TABLERESULTS, NO_INFOMSGS;


/*--------------------------------------------------------------
  10. Resumo de problemas
--------------------------------------------------------------*/
SELECT
    d.name AS BancoDados,
    d.state_desc AS StatusBanco,
    d.recovery_model_desc AS ModeloRecuperacao,
    CASE
        WHEN d.state_desc <> 'ONLINE' THEN 'CRÍTICO'
        WHEN d.is_auto_close_on = 1 THEN 'ALERTA'
        WHEN d.is_auto_shrink_on = 1 THEN 'ALERTA'
        WHEN d.page_verify_option_desc <> 'CHECKSUM' THEN 'ALERTA'
        WHEN SUSER_SNAME(d.owner_sid) IS NULL THEN 'ALERTA'
        ELSE 'SAUDÁVEL'
    END AS Classificacao
FROM sys.databases AS d
ORDER BY
    CASE
        WHEN d.state_desc <> 'ONLINE' THEN 1
        WHEN d.is_auto_close_on = 1
          OR d.is_auto_shrink_on = 1
          OR d.page_verify_option_desc <> 'CHECKSUM'
          OR SUSER_SNAME(d.owner_sid) IS NULL THEN 2
        ELSE 3
    END,
    d.name;


--Para executar uma verificação física e lógica completa em um banco específico,
--use separadamente:

DBCC CHECKDB (N'NomeDoBanco')
WITH NO_INFOMSGS, ALL_ERRORMSGS;