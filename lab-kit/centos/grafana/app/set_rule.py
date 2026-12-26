"""Change one learning setting without rebuilding the bridge or the dashboard."""
import argparse
import json
from pathlib import Path

SETTINGS = Path(__file__).resolve().parent.parent / "state" / "settings.json"
DEFAULT = {"cancel_code": None, "address_key": None, "window_seconds": 30}


def load_settings(path=SETTINGS):
    if not path.exists():
        return dict(DEFAULT)
    data = json.loads(path.read_text())
    if set(data) != set(DEFAULT):
        raise ValueError("Unsupported rule fields")
    if data["cancel_code"] is not None and data["cancel_code"] not in tuple(str(i) for i in range(6)):
        raise ValueError("cancel_code must be a string from 0 to 5 or null")
    if data["address_key"] not in (None, "CUST_ID"):
        raise ValueError("address_key must be CUST_ID or null")
    if type(data["window_seconds"]) is not int or data["window_seconds"] not in (30, 60):
        raise ValueError("window_seconds must be 30 or 60")
    return data


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("rule", choices=("filter", "join", "window", "reset"))
    parser.add_argument("value", nargs="?")
    args = parser.parse_args()
    if not SETTINGS.parent.joinpath("lab.json").exists():
        parser.error("run bash start.sh first")
    if (args.rule == "reset") != (args.value is None):
        parser.error("reset needs no value; other rules need one")
    data = dict(DEFAULT) if args.rule == "reset" else load_settings()
    if args.rule != "reset":
        name = {"filter": "cancel_code", "join": "address_key", "window": "window_seconds"}[args.rule]
        try:
            data[name] = int(args.value) if args.rule == "window" else args.value
        except ValueError:
            parser.error("window must be 30 or 60")
    from tempfile import NamedTemporaryFile
    with NamedTemporaryFile(mode="w", dir=str(SETTINGS.parent), delete=False) as file:
        temp = Path(file.name)
        json.dump(data, file)
    try:
        load_settings(temp)
        temp.replace(SETTINGS)
    except ValueError as error:
        parser.error(str(error))
    finally:
        if temp.exists():
            temp.unlink()
    print(json.dumps(data))


if __name__ == "__main__":
    main()
