#!/usr/bin/env python3
import json
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent
binary = sys.argv[1] if len(sys.argv) > 1 else str(root / ".build/debug/SnapFlow")
fixture = json.loads((root / "Contracts/record-v1.json").read_text())
with tempfile.TemporaryDirectory(prefix="snapflow-record-contract-") as directory:
    for case in fixture["cases"]:
        command = [binary]
        for index, argument in enumerate(case["arguments"]):
            if argument == "record":
                command.append(argument)
            elif index > 0 and case["arguments"][index - 1] == "--output":
                command.append(str(Path(directory) / argument))
            else:
                command.append(argument)
        process = subprocess.run(command, capture_output=True, text=True, cwd=directory)
        assert process.returncode == case["exitCode"], (case["name"], process.stdout, process.stderr)
        payload = json.loads(process.stdout if process.returncode == 0 else process.stderr)
        assert payload["ok"] == (process.returncode == 0), (case["name"], payload)
        if process.returncode == 0:
            for key, expected in case.get("result", {}).items():
                assert payload["result"].get(key) == expected, (case["name"], key, payload)
            if "displayFields" in case:
                displays = payload["result"]["displays"]
                assert displays and payload["result"]["displayCount"] == len(displays), (case["name"], payload)
                for display in displays:
                    assert all(key in display for key in case["displayFields"]), (case["name"], display)
                    assert display["id"] > 0 and display["width"] > 0 and display["height"] > 0, (case["name"], display)
                assert sum(display["primary"] for display in displays) == 1, (case["name"], displays)
        else:
            assert payload["error"]["code"] == case["errorCode"], (case["name"], payload)
        if "--dry-run" in case["arguments"] and "--output" in case["arguments"]:
            output = Path(directory) / case["arguments"][case["arguments"].index("--output") + 1]
            assert not output.exists(), (case["name"], "dry-run created output", output)
        print(f"PASS {case['name']}")
print(f"{len(fixture['cases'])} record contract cases passed")
