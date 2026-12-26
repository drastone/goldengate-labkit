import argparse
import fcntl
import sys
import time

from lab import ROOT, STATE, settings, sql


def main():
    parser = argparse.ArgumentParser(description="Commit 8 ordinary trades and 2 high-value cancellations to the lab Source.")
    parser.add_argument("--yes", action="store_true", help="confirm 10 inserts into the configured SOE.CFUND_DT")
    if not parser.parse_args().yes:
        parser.error("this writes 10 new rows to the lab Source; rerun with --yes to confirm")
    if not (STATE / "lab.json").is_file():
        parser.error("run bash start.sh first")
    values = settings()
    summary = STATE / "latest-summary.json"
    if not summary.exists() or time.time() - summary.stat().st_mtime > 8:
        parser.error("Grafana bridge is not streaming; run bash start.sh")
    with (STATE / "load.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            parser.error("a demo load is already running")
        print("Source: {} / {}; committing 10 lab rows...".format(values["source"], values["pdb"]), flush=True)
        body = (ROOT / "workload.sql").read_text().replace("@EXPECTED_PDB@", values["pdb"])
        statements = body.removeprefix("set serveroutput on\n").removesuffix("/\n")
        result = sql(values, statements, workload=True)
    lines = [line.strip() for line in result.splitlines() if line.startswith(("COMMIT ", "RUN="))]
    if len(lines) != 11:
        raise RuntimeError("Expected 10 confirmation lines. Inspect the Source before repeating the load.")
    print("\n".join(lines))


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError) as error:
        sys.exit(str(error))
