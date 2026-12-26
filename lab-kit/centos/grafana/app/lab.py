import json
import re
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parent
STATE = ROOT.parent / "state"
TOPIC = "SOE.CFUND_DT"


def settings():
    return json.loads((STATE / "lab.json").read_text())


def sql(values, statements, workload=False):
    ps = subprocess.run(["java", "-Doracle.net.CONNECT_TIMEOUT=5000", "-Doracle.jdbc.ReadTimeout=22000",
                         "--class-path", str(ROOT / "ojdbc11.jar"), str(ROOT / "SourceSql.java"),
                         values["dsn"], values["pdb"], values["db_host_id"],
                         "workload" if workload else "query"],
                        input=statements, capture_output=True, encoding="utf-8", timeout=32)
    if ps.returncode:
        message = ps.stderr.strip().splitlines()
        raise RuntimeError("Source JDBC: " + (message[0] if message else "no SQL status"))
    return ps.stdout


def kafka(values):
    return Path(values["kafka_home"])


def offsets(values):
    cmd = [str(kafka(values) / "bin/kafka-get-offsets.sh"), "--bootstrap-server", "127.0.0.1:9092",
           "--topic", TOPIC, "--time", "latest"]
    result = subprocess.check_output(cmd, encoding="utf-8", timeout=14).splitlines()
    match = re.fullmatch(re.escape(TOPIC) + r":0:(\d+)", result[0]) if len(result) == 1 else None
    if not match:
        raise RuntimeError("Expected partition 0 of " + TOPIC)
    return match[1]
