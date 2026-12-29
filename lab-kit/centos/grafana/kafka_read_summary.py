import json
import subprocess
import sys


def main(command):
    row_format = "{:>8}  {:>12}  {:>8}  {:>14}"
    print(row_format.format("OFFSET", "KEYS", "OP_GUBUN", "FUND_AMT"), flush=True)
    with subprocess.Popen(command, stdout=subprocess.PIPE, encoding="utf-8") as consumer:
        try:
            for line in consumer.stdout:
                prefix, message = line.rstrip("\n").split("\t", 1)
                label, offset = prefix.split(":", 1)
                if label != "Offset" or not offset.isdecimal():
                    raise ValueError("missing Kafka offset")
                event = json.loads(message)
                print(row_format.format(offset, event["KEYS"], event["OP_GUBUN"],
                                        event["FUND_AMT"]), flush=True)
        except (KeyError, TypeError, ValueError) as error:
            print("Cannot summarize Kafka output: {}".format(error), file=sys.stderr)
            if consumer.poll() is None:
                consumer.terminate()
            return 1
        return consumer.wait()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
