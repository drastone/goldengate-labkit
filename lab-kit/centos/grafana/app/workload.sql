set serveroutput on
declare
  l_base number;
  l_dt varchar2(8) := to_char(sysdate, 'YYYYMMDD');
  l_run varchar2(45) := 'GRAFANA-LAB-' || to_char(systimestamp, 'YYYYMMDDHH24MISSFF3');
  l_amount number;
  l_op varchar2(2);
  l_rows pls_integer := 0;
  l_customers pls_integer;
  l_funds pls_integer;
begin
  if user <> 'SOE' or sys_context('USERENV','CON_NAME') <> '@EXPECTED_PDB@' then
    raise_application_error(-20001,'Expected the configured Source PDB and SOE account');
  end if;
  select count(distinct cust_id) into l_customers
  from address where lat between -90 and 90 and lon between -180 and 180;
  select count(*) into l_funds from fundm;
  if l_customers < 10 or l_funds < 4 then
    raise_application_error(-20002,'Complete the Chapter 15 reference data preparation');
  end if;
  select nvl(max(keys),0) + 100000 into l_base from cfund_dt;
  for r in (
    select a.cust_id,f.fund_code,f.fund_name,a.rn
    from (select cust_id,row_number() over(order by cust_id) rn
          from (select distinct cust_id from address
                where lat between -90 and 90 and lon between -180 and 180)) a
    join (select fund_code,fund_name,row_number() over(order by fund_code) rn from fundm) f
      on f.rn=mod(a.rn-1,4)+1
    where a.rn<=10
    order by a.rn
  ) loop
    l_op := case r.rn when 3 then '5' when 8 then '5' when 2 then '2'
                             when 5 then '4' when 9 then '3' when 10 then '0' else '1' end;
    l_amount := case r.rn when 3 then 4500000 when 8 then 9000000 else 650000 end;
    insert into cfund_dt
      (dt,keys,cust_id,fund_code,fund_name,fund_price,fund_cnt,fund_amt,
       fund_description,op_gubun,op_gubun2,cnt,start_dt)
    values
      (l_dt,l_base+r.rn,r.cust_id,r.fund_code,r.fund_name,'1000',l_amount/1000,l_amount,
       l_run,l_op,l_op,1,to_char(systimestamp,'YYYY-MM-DD HH24:MI:SS'));
    commit;
    l_rows := l_rows+1;
    dbms_output.put_line('COMMIT keys='||(l_base+r.rn)||' op='||l_op||' amount='||l_amount);
    if r.rn < 10 then dbms_session.sleep(1); end if;
  end loop;
  if l_rows <> 10 then raise_application_error(-20003,'Expected 10 commits'); end if;
  dbms_output.put_line('RUN='||l_run);
end;
/
