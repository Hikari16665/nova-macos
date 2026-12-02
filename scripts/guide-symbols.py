#!/usr/bin/env python3
"""使用引导（nova-schema/guide/guide.json）里「符号和日期」一步要用的符号表。

guide.json 的 symbolSets 列出 oszq、ojt、osx、obq 能上屏的全部符号，引导按它判断用户是不是真的打出了符号。
这些符号来自方案：symbols.yaml 的 punctuator/symbols（/szq、/jt、/sx、/bq），obq 前面还有
lua/nova_phrases.lua 的 EMOJI。方案改了符号表就要重新生成：

    python3 -I scripts/guide-symbols.py          # 改写 guide.json 的 symbolSets
    python3 -I scripts/guide-symbols.py --check  # 只核对，不一致时退出码 1（scripts/test-guide.sh 调用）
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GUIDE = ROOT / "nova-schema/guide/guide.json"
SETS = {"oszq": "szq", "ojt": "jt", "osx": "sx"}


def table(text, name):
    m = re.search(r"'/%s': \[ (.*?) \]" % name, text)
    if not m:
        sys.exit(f"symbols.yaml 里没有 /{name}")
    return [s.strip() for s in m.group(1).split(",") if s.strip()]


def emoji(lua):
    m = re.search(r"local EMOJI = \{(.*?)\n\}", lua, re.S)
    if not m:
        sys.exit("nova_phrases.lua 里没有 EMOJI")
    return re.findall(r'"([^"]+)"', m.group(1))


def build():
    yaml = (ROOT / "nova-schema/symbols.yaml").read_text(encoding="utf-8")
    lua = (ROOT / "nova-schema/lua/nova_phrases.lua").read_text(encoding="utf-8")
    sets = {code: table(yaml, name) for code, name in SETS.items()}
    sets["obq"] = emoji(lua) + table(yaml, "bq")
    return sets


def render(sets):
    lines = [f'    "{code}": {json.dumps(items, ensure_ascii=False)}' for code, items in sets.items()]
    return '"symbolSets": {\n' + ",\n".join(lines) + "\n  }"


def main():
    text = GUIDE.read_text(encoding="utf-8")
    sets = build()
    current = json.loads(text).get("symbolSets", {})
    if "--check" in sys.argv:
        if current != sets:
            print("guide.json 的 symbolSets 和方案的符号表不一致，运行 python3 -I scripts/guide-symbols.py 重新生成")
            sys.exit(1)
        print("symbolSets OK")
        return
    new = re.sub(r'"symbolSets": \{.*?\n?\s*\}(?=\s*\}\s*$)', lambda _: render(sets), text, flags=re.S)
    json.loads(new)
    GUIDE.write_text(new, encoding="utf-8")
    print("已更新", GUIDE.relative_to(ROOT))


if __name__ == "__main__":
    main()
