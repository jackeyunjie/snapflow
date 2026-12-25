# -*- coding: utf-8 -*-
"""Windows 侧 SnapFlow Agent CLI 真实调用示例（全部用 argv 数组 + 显式 --output + 隔离临时目录）。
用法：python windows-agent-示例.py "<解压目录里的 SnapFlow.Windows.Cli.exe 完整路径>"
"""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

if len(sys.argv) < 2:
    raise SystemExit('请传入 SnapFlow.Windows.Cli.exe 的完整路径，例如：python windows-agent-示例.py "C:\\SnapFlow\\SnapFlow.Windows.Cli.exe"')

cli = str(Path(sys.argv[1]).resolve())
out_dir = Path(__file__).resolve().parent
work = Path(tempfile.mkdtemp(prefix="snapflow-agent-demo-"))

# 用隔离环境变量避免读取或改写用户自己的应用数据
env = dict(os.environ)
env["SNAPFLOW_HOME"] = str(work / "snapflow-home")


def run_cli(args, timeout=60):
    p = subprocess.run([cli] + args, capture_output=True, text=True, encoding="utf-8", env=env, timeout=timeout)
    raw = p.stdout if p.returncode == 0 else p.stderr
    data = json.loads(raw)
    return p.returncode, data


results = {}

# 1. 版本与体检
rc, ver = run_cli(["version", "--json"])
assert rc == 0 and ver["ok"] is True
results["1_version"] = ver["result"]

rc, doc = run_cli(["doctor", "--json"], timeout=60)
assert rc == 0 and doc["ok"] is True
results["2_doctor_summary"] = {
    "cliVersion": doc["result"]["cliVersion"],
    "availableCapabilitiesCount": len(doc["result"]["availableCapabilities"]),
    "availableCapabilities": doc["result"]["availableCapabilities"],
    "mediaToolsAvailable": doc["result"]["mediaTools"]["available"],
}

# 2. table-shot --input 生成分带图（无隐私示例表格，成品 PNG 保存在本示例目录）
table_md = out_dir / "table-示例.md"
table_png = out_dir / "table-分带示例.png"
if table_png.exists():
    table_png.unlink()
rc, ts = run_cli([
    "table-shot", "--input", str(table_md), "--layout", "banded",
    "--output", str(table_png), "--json"
])
assert rc == 0 and ts["ok"] is True and table_png.exists()
results["3_table_shot_real"] = ts["result"]

# 3. table-shot 防覆盖验证（不加 --overwrite 重跑同一输出应返回退出码 6）
rc_dup, dup = run_cli([
    "table-shot", "--input", str(table_md), "--layout", "banded",
    "--output", str(table_png), "--json"
])
assert rc_dup == 6 and dup["ok"] is False and dup["error"]["code"] == "OUTPUT_EXISTS"
results["4_no_overwrite_guard_verified"] = {"exitCode": rc_dup, "error": dup["error"]}

# 4. record --dry-run（只验证参数，不真录、不写文件）
out_mp4 = work / "demo-plan.mp4"
rc_dry, dry = run_cli([
    "record", "--rect", "0,0,640,360", "--format", "mp4", "--audio", "system",
    "--duration", "5", "--output", str(out_mp4), "--dry-run", "--json"
])
assert rc_dry == 0 and dry["ok"] is True and dry["result"]["dryRun"] is True and not out_mp4.exists()
results["5_record_dry_run"] = dry["result"]

(out_dir / "实测结果.json").write_text(json.dumps(results, ensure_ascii=False, indent=2), encoding="utf-8")
print("ALL WINDOWS AGENT EXAMPLES PASSED. Saved ->", out_dir / "实测结果.json")
