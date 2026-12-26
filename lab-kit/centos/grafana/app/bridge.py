import collections
import datetime
import json
import os
import queue
import signal
import subprocess
import threading
import time
import urllib.request
from set_rule import load_settings
from lab import TOPIC, STATE, kafka, offsets, settings, sql

KST = datetime.timezone(datetime.timedelta(hours=9))


def references(values):
    query = """
set transaction read only;
select 'fund|'||json_object('code' value fund_code,'label' value fund_name) from soe.fundm;
select 'op|'||json_object('code' value op_gubun,'label' value op_name) from soe.opm;
select 'address|'||json_object('code' value cust_id,'region' value juso,'lat' value lat,'lon' value lon)
from (select cust_id,juso,lat,lon,
             row_number() over(partition by cust_id order by lat,lon,juso) rn
      from soe.address where lat between -90 and 90 and lon between -180 and 180)
where rn=1;
with calculated_totals as (
    select coalesce(sum(case when op_gubun in ('0','1','2') then fund_amt end),0) paid,
           coalesce(sum(case when op_gubun in ('3','5') then fund_amt end),0) refunded
    from soe.cfund_dt
)
select 'totals|'||json_object('code' value op_gubun,'label' value gubun,'value' value tot_amt)
from (
    select op_gubun,gubun,tot_amt from soe.tot_amt
    union all
    select 'P','적립금총액',paid from calculated_totals where not exists (select 1 from soe.tot_amt)
    union all
    select 'M','환급금총액',refunded from calculated_totals where not exists (select 1 from soe.tot_amt)
) order by op_gubun;
"""
    raw = sql(values, query)
    data = collections.defaultdict(dict)
    for line in raw.splitlines():
        if "|" in line:
            name,value = line.split("|",1)
            row = json.loads(value)
            data[name][str(row["code"])] = row
    if not all(data[key] for key in ("fund","op","address","totals")) or "5" not in data["op"]:
        raise RuntimeError("Missing Oracle reference data in Source. Finish Chapter 15.")
    return data


def summarize(events, refs, rules):
    counts, amounts, units, fund_out = (collections.Counter() for _ in range(4))
    cancels, missing = [], 0
    for _, row in events:
        op_code = str(row.get("OP_GUBUN"))
        op = refs["op"].get(op_code)
        fund = refs["fund"].get(str(row.get("FUND_CODE")))
        if not op or not fund:
            missing += 1
            continue
        try:
            value = int(row["FUND_AMT"])
            quantity = int(row.get("FUND_CNT") or 0)
        except (TypeError, ValueError, KeyError):
            missing += 1
            continue
        label = op["label"]
        counts[label] += 1
        amounts[label] += value
        units[fund["label"]] += quantity
        if op_code == rules["cancel_code"]:
            fund_out[fund["label"]] += value
            cancels.append((str(row["CUST_ID"]),value,fund["label"],row["POS"]))
    aliases = {c:"고객 {:02d}".format(i+1) for i,c in enumerate(sorted({r[0] for r in cancels}))}
    points, cases = {}, []
    for customer,value,fund,pos in sorted(cancels, key=lambda row: (-row[1],row[3])):
        address = refs["address"].get(customer) if rules["address_key"] == "CUST_ID" else None
        region = "주소 미연결"
        if address:
            region = " ".join((address["region"] or "").split()[:2]) or "지역 미확인"
            points[customer] = {"customer":aliases[customer],"region":region,
                                "lat":address["lat"],"lon":address["lon"]}
        cases.append({"customer":aliases[customer],"amount":value,"fund":fund,"region":region,"pos":pos})
    cancel_label = refs["op"]["5"]["label"]
    ratio = lambda part, whole: round(part / whole * 100, 2) if whole else 0
    return {"counts":dict(counts),"amounts":dict(amounts),"units":dict(units),
            "points":list(points.values()),"cases":cases[:20],
            "outflow":[{"label":k,"value":n} for k,n in fund_out.most_common()],
            "totals":[{"label":item["label"],"value":item["value"]} for item in refs["totals"].values()],
            "countShare":ratio(counts[cancel_label],sum(counts.values())),
            "amountShare":ratio(amounts[cancel_label],sum(amounts.values())),
            "totalCount":sum(counts.values()),"totalAmount":sum(amounts.values()),
            "cancelCount":counts[cancel_label],"cancelAmount":amounts[cancel_label],
            "branchCount":len(cancels),"matchedPoints":len(points),"unjoined":missing,
            "windowSeconds":rules["window_seconds"]}


def main():
    values = settings()
    refs = references(values)
    live_token = (STATE / "live-token").read_text().strip()
    number = offsets(values)
    cmd = [str(kafka(values) / "bin/kafka-console-consumer.sh"), "--bootstrap-server", "127.0.0.1:9092",
        "--topic", TOPIC, "--partition", "0", "--offset", number,
        "--consumer-property", "enable.auto.commit=false", "--property", "print.timestamp=true"]
    events = collections.deque()
    incoming = queue.Queue(maxsize=10000)
    stopped = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stopped.set())
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, encoding="utf-8")

    def consume():
        for line in proc.stdout:
            try:
                stamp,payload = line.rstrip("\n").split("\t",1)
                record = json.loads(payload)
                if isinstance(record, dict):
                    incoming.put((int(stamp.split(":")[1])/1000, record), timeout=5)
            except (IndexError, ValueError):
                continue
        incoming.put(None)

    def send(snap):
        data = json.dumps(snap,ensure_ascii=False,separators=(",",":"))
        line = "snapshot snapshot=" + json.dumps(data,ensure_ascii=False)
        req = urllib.request.Request(values["api"]+"/api/live/push/book-cdc-alt",data=line.encode(),
              headers={"Authorization":"Bearer "+live_token,"Content-Type":"text/plain"})
        with urllib.request.urlopen(req,timeout=5) as response:
            response.read()

    threading.Thread(target=consume,daemon=True).start()
    saved = STATE/"latest-summary.json"
    last = 0
    last_pushed = 0
    rules = load_settings()
    print("Kafka consumer starting at offset "+number,flush=True)
    try:
        while not stopped.is_set():
            try:
                item = incoming.get(timeout=0.18)
                if item is None:
                    raise RuntimeError("Kafka reader exited. Check Kafka and rerun start.sh.")
                ts,row = item
                if row.get("TABLE_NAME")==TOPIC and row.get("OP_TYPE")=="I" and row.get("POS"):
                    last = max(last,ts)
                    events.append((ts,row))
            except queue.Empty:
                pass
            now = time.time()
            if now-last_pushed >= 0.7:
                try:
                    rules = load_settings()
                except (ValueError, OSError):
                    pass
                events = collections.deque((ts,row) for ts,row in events if ts > now-60)
                current = [(ts,row) for ts,row in events if ts > now-rules["window_seconds"]]
                held = dict(summarize(current,refs,rules),eventTs=last,asOf=now)
                last_text = datetime.datetime.fromtimestamp(last,KST).strftime("%H:%M:%S") if last else "대기 중"
                send(dict(held,last=last_text))
                tmp = saved.with_suffix(".tmp")
                tmp.write_text(json.dumps({k:held[k] for k in ("totalCount","branchCount","matchedPoints",
                    "windowSeconds","amountShare","unjoined","eventTs","asOf")}),encoding="utf-8")
                os.replace(str(tmp),str(saved))
                last_pushed = now
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=6)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


if __name__ == "__main__":
    main()
