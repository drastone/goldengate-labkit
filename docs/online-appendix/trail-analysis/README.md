# 13장 온라인 부록: APEX 통합 Console에서 Trail 분석

그림 13.14와 13.15의 절차를 App 101에서 따라 한다. 필요한 trail 파일만 내려받고, 트랜잭션별 레코드 수와 함께 변경된 테이블을 확인한다. 별도의 CLI 도구를 설치할 필요는 없다.

## Trail 파일 내려받기와 분석

1. Target DB의 APEX/ORDS와 GoldenGate deployment가 실행 중인 상태에서 App 101을 연다. **Trails**에서 분석할 deployment와 trail을 확인한다.
2. 다운로드 화면에서 **Sequence Start**와 **Sequence End**에 목록에서 확인한 번호를 입력한다. 먼저 파일 하나로 확인하려면 같은 번호를 두 칸에 넣는다. 예를 들어 `ca`의 sequence `6`이 목록에 있으면 양쪽에 `6`을 입력한다.
3. **Submit**을 누르면 Console이 GoldenGate Administration Service의 REST API에 `GET /trails/{trail}/sequences/{sequence}` 요청을 보낸다. Lab Kit에서는 받은 파일을 Target DB 컨테이너의 `/home/oracle/msa/trails`에 저장한다. 예시 파일명은 `ca000000006`이다. 브라우저의 다운로드 폴더에는 저장되지 않는다.
4. **Analyze**를 누르면 Console이 같은 범위의 trail을 파서에 넘긴다. 분석 화면에서 **Filter CNT**를 `1000`으로 설정하면, 이 분석 범위에서 집계한 trail 레코드 수가 1,000개 이상인 트랜잭션 후보가 표시된다. 결과가 없으면 기준값을 낮추거나 트랜잭션의 시작과 끝이 포함된 범위를 선택한다.

**실습 환경에서만 실행한다.** Analyze를 다시 실행하면 App 101의 공유 분석 파일 `lgd.dat`와 분석 테이블이 갱신된다. 여러 사람이 같은 분석 스키마를 사용한다면 먼저 실행 시간을 조율한다. Trail에는 실제 변경 값이 들어갈 수 있으므로 운영 파일, 분석 결과, 인증 정보를 공개 저장소에 올리지 않는다.

## Analyze가 준비하는 데이터

| 순서 | App 101의 처리 |
| --- | --- |
| 파서 호출 | 선택한 sequence 범위의 바이너리 trail을 읽어 파이프로 구분된 `lgd.dat`를 만든다. |
| External table | Oracle DIRECTORY `TRAILS`의 `lgd.dat`를 `ORACLE_LOADER`로 읽는 `GGADMIN.LGD`를 정의한다. `FILE_NO`, `FILE_NAME`과 파서가 기록한 `RESV1`~`RESV13`을 읽는다. |
| CTAS | `CREATE TABLE … AS SELECT …`로 `GGADMIN.LGD_TMP`를 만든다. `RESV10`의 RBA를 숫자로 읽고 파일 순서와 결합한 `GLOBAL_RBA`로 여러 파일의 레코드 순서를 구분한다. |
| 후보 조회 | 끝 레코드(`x02`)와 그 앞의 시작 레코드(`x00`) 사이를 양끝 포함해 센다. 두 경계가 들어 있는 정상적인 분석 범위를 전제로 하며, 구현에서는 `TransId`를 별도로 비교하지 않는다. |

App 101의 [공개 SQL 내보내기 파일](../../../lab-kit/oracle/pkg/f101_ogg_console.sql)에서 `recreate_analysis_tables`, `P10_FILTER_CNT`, `Related Tables and LOB Context`를 검색하면 external table 정의, CTAS 및 화면 조회 SQL을 확인할 수 있다. 앱이 이 객체를 준비하므로 내보내기 파일에서 DDL만 따로 복사해 실행할 필요는 없다.

## 트랜잭션 하나를 SQL로 확인하기

**Analyze**가 끝난 뒤 Target DB에서 `GGADMIN.LGD_TMP`를 조회할 수 있는 실습 계정으로 아래 SQL을 실행한다. 첫 조회 결과에서 같은 트랜잭션의 `(x00)`, `(x02)` 레코드를 골라 `GLOBAL_RBA`를 각각 `:start_rba`, `:end_rba`에 숫자로 바인딩한다. 화면의 파일 내부 RBA를 `GLOBAL_RBA`와 혼동하지 않는다.

```sql
SELECT global_rba, file_name, resv1 AS transind, resv11 AS trail_table
FROM ggadmin.lgd_tmp
WHERE resv1 IN ('(x00)', '(x02)')
ORDER BY global_rba
FETCH FIRST 40 ROWS ONLY;

SELECT COUNT(*) AS trail_record_count,
       COUNT(DISTINCT TRIM(resv11)) AS changed_table_count,
       LISTAGG(DISTINCT TRIM(resv11), ', ' ON OVERFLOW TRUNCATE)
         WITHIN GROUP (ORDER BY TRIM(resv11)) AS tables_in_transaction
FROM ggadmin.lgd_tmp
WHERE global_rba BETWEEN :start_rba AND :end_rba;
```

`TRAIL_RECORD_COUNT`는 변경된 업무 행 수와 반드시 같지는 않다. `CHANGED_TABLE_COUNT`가 2 이상이면 같은 트랜잭션에서 여러 테이블이 변경된 후보다. 그 목록에서 **Target에 같은 이름으로 적용된** 테이블의 LOB 컬럼을 확인한다. 예를 들어 테이블 이름이 `SOE.CFUND_DT`라면 `:table_owner`에 `SOE`, `:table_name`에 `CFUND_DT`를 넣는다. Source와 Target의 매핑 이름이 다르면 Target 쪽 이름을 사용한다.

```sql
SELECT owner, table_name, column_name, data_type
FROM all_tab_columns
WHERE owner = UPPER(:table_owner)
  AND table_name = UPPER(:table_name)
  AND data_type IN ('BLOB', 'CLOB', 'NCLOB')
ORDER BY column_id;
```

LOB 컬럼이 조회돼도 그 컬럼이 실제로 변경됐다는 뜻은 아니다. Replicat 지연이 늘어난 시간대에 어떤 테이블에서 대량 변경이 있었는지와 함께 확인해 원인 후보를 좁힌다.
