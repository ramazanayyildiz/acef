#!/usr/bin/env python3
"""Check one PM criterion against a runner's machine-readable result for a candidate."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys


def evaluate(root, ref, candidate, result):
    name = Path(ref["source"])
    path = (root / name).resolve(strict=True)
    if name.is_absolute() or not path.is_relative_to(root):
        raise ValueError("criterion source outside project")
    content = path.read_bytes()
    digest = hashlib.sha256(content).hexdigest()
    if digest != ref["source_sha256"]:
        raise ValueError("criterion source changed")
    line = ref["line"]
    lines = content.decode().splitlines()
    cid = ref["id"]
    if (not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,99}", cid)
            or type(line) is not int or not 1 <= line <= len(lines)
            or lines[line-1].strip() != ref["statement"]
            or not re.search(r"(?<![\w.-])" + re.escape(cid) + r"(?![\w.-])", lines[line-1])):
        raise ValueError("criterion locator does not match its source")
    if candidate is not None and not re.fullmatch(r"[a-f0-9]{40}|[a-f0-9]{64}", candidate):
        raise ValueError("expected full candidate identifier")
    status = "NOT RUN"
    if result is not None:
        if not candidate or result["candidate"] != candidate or result["source_sha256"] != digest:
            raise ValueError("runner result belongs to another candidate or source version")
        cases = [row for row in result["cases"] if row["id"] == cid]
        if len(cases) != 1 or cases[0]["status"] not in ("PASS", "FAIL", "NOT RUN"):
            raise ValueError("missing, duplicate or invalid criterion result")
        status = cases[0]["status"]
    return {"id": cid, "source": str(name), "line": line, "source_sha256": digest,
            "candidate": candidate, "status": status}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, required=True)
    parser.add_argument("--criterion", required=True, help="PM criterion JSON, or - for stdin")
    parser.add_argument("--candidate", help="full product candidate identifier")
    parser.add_argument("--result", type=Path, help="runner JSON containing candidate, source_sha256 and cases")
    parser.add_argument("--result-sha256", help="expected artifact digest from the canonical run record")
    args = parser.parse_args()
    try:
        ref = json.load(sys.stdin) if args.criterion == "-" else json.loads(Path(args.criterion).read_text())
        result = None
        if args.result or args.result_sha256:
            if not args.result or not args.result_sha256:
                raise ValueError("supply both the runner artifact and its recorded digest")
            raw = args.result.read_bytes()
            if hashlib.sha256(raw).hexdigest() != args.result_sha256:
                raise ValueError("runner artifact changed")
            result = json.loads(raw)
        record = evaluate(args.project_root.resolve(strict=True), ref, args.candidate, result)
        if result is not None:
            record["result_sha256"] = args.result_sha256
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.exit(2, f"criterion unverified: {error}\n")
    print(json.dumps(record, ensure_ascii=False))
    return 0 if record["status"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
