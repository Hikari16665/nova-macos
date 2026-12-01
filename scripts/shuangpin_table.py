#!/usr/bin/env python3
"""生成各家双拼插件的换键表 plugins/<id>/keys.tsv（lua/nova_quanpin.lua 读它）。

用法：scripts/shuangpin_table.py nova-schema/nova_quanpin.txt plugins [万象的 wanxiang_algebra.yaml]

Nova 内部始终是自然码双拼。用别家双拼时，每两个键查这张表得到音节，再从 nova_quanpin.txt
查到自然码编码。keys.tsv 每行：<两个键>\t<音节>，按键排序。格式见 docs/plugins.md。

- 自然码（zrm）：nova_quanpin.txt 里音节的自然码编码，原样列出。Nova 用自然码时不查这张表，
  列出来是给校验和键位图用的。
- 小鹤、微软、搜狗：拼写规则照搬 Rime 的拼写运算，小鹤、微软取自 rime/rime-double-pinyin，
  搜狗取自 iDvel/rime-ice（下面的 SCHEMES）。
- 从万象继承的方案：读万象 wanxiang_algebra.yaml 里 pro: 下各方案的拼写规则（WANXIANG）。
  万象的规则作用在带声调、带辅助码的编码上（zhōng;xx），这里给每个音节造 5 个不带辅助码的编码
  （4 个声调加轻声），跑一遍规则，取 `;` 前面的两个键。
  蓝天、国标改用 base: 下的规则：pro: 里蓝天没有零声母规则（a、e、o、ang、eng 打不出），
  国标的 er 变成一个键 l。base: 里这两处是对的，其余和 pro: 一样（SECTION_OF）。
  不收：乱序17（只用 17 个键）；万象双拼（同一个韵母按声调落在不同的键上，去掉声调后
  五百多对键对到不止一个音节，一百多个音节打不出来，不是「两个键一个音节」能表示的）。

音节表和词频取自 nova_quanpin.txt。两个音节落到同一对键时留词频高的；万象来的方案里，
只由 derive 分出来的写法让给别的音节原有的写法。打不出来的音节打在 stderr 上，
自然码里本来也分不开的（lo 和 luo 都是 lo）不算。首道、蓝天、大牛的 den 和 dia 是同一对键（dk），
留了 dia，den 写进这三个插件 manifest 的 unreachable。
"""
import re
import sys
import unicodedata
from pathlib import Path

SCHEMES = {
    "flypy": [
        "derive/^([jqxy])u$/$1v/",
        "derive/^([aoe])([ioun])$/$1$1$2/",
        "xform/^([aoe])(ng)?$/$1$1$2/",
        "xform/iu$/Q/", "xform/(.)ei$/$1W/", "xform/uan$/R/", "xform/[uv]e$/T/", "xform/un$/Y/",
        "xform/^sh/U/", "xform/^ch/I/", "xform/^zh/V/", "xform/uo$/O/", "xform/ie$/P/",
        "xform/i?ong$/S/", "xform/ing$|uai$/K/", "xform/(.)ai$/$1D/", "xform/(.)en$/$1F/",
        "xform/(.)eng$/$1G/", "xform/[iu]ang$/L/", "xform/(.)ang$/$1H/", "xform/ian$/M/",
        "xform/(.)an$/$1J/", "xform/(.)ou$/$1Z/", "xform/[iu]a$/X/", "xform/iao$/N/",
        "xform/(.)ao$/$1C/", "xform/ui$/V/", "xform/in$/B/",
    ],
    "mspy": [
        "derive/^([jqxy])u$/$1v/",
        "derive/^([aoe].*)$/o$1/",
        "xform/^([ae])(.*)$/$1$1$2/",
        "xform/iu$/Q/", "xform/[iu]a$/W/", "xform/er$|[uv]an$/R/", "xform/[uv]e$/T/",
        "xform/v$|uai$/Y/", "xform/^sh/U/", "xform/^ch/I/", "xform/^zh/V/", "xform/uo$/O/",
        "xform/[uv]n$/P/", "xform/i?ong$/S/", "xform/[iu]ang$/D/", "xform/(.)en$/$1F/",
        "xform/(.)eng$/$1G/", "xform/(.)ang$/$1H/", "xform/ian$/M/", "xform/(.)an$/$1J/",
        "xform/iao$/C/", "xform/(.)ao$/$1K/", "xform/(.)ai$/$1L/", "xform/(.)ei$/$1Z/",
        "xform/ie$/X/", "xform/ui$/V/", "derive/T$/V/", "xform/(.)ou$/$1B/", "xform/in$/N/",
        "xform/ing$/;/",
    ],
    "sogou": [
        "derive/^([jqxy])u$/$1v/",
        "derive/^([aoe].*)$/o$1/",
        "xform/^([ae])(.*)$/$1$1$2/",
        "xform/iu$/Q/", "xform/[iu]a$/W/", "xform/er$|[uv]an$/R/", "xform/[uv]e$/T/",
        "xform/v$|uai$/Y/", "xform/^sh/U/", "xform/^ch/I/", "xform/^zh/V/", "xform/uo$/O/",
        "xform/[uv]n$/P/", "xform/(.)i?ong$/$1S/", "xform/[iu]ang$/D/", "xform/(.)en$/$1F/",
        "xform/(.)eng$/$1G/", "xform/(.)ang$/$1H/", "xform/ian$/M/", "xform/(.)an$/$1J/",
        "xform/iao$/C/", "xform/(.)ao$/$1K/", "xform/(.)ai$/$1L/", "xform/(.)ei$/$1Z/",
        "xform/ie$/X/", "xform/ui$/V/", "xform/(.)ou$/$1B/", "xform/in$/N/", "xform/ing$/;/",
    ],
}

# 万象的方案名 → 插件 id。乱序17 不收（只用 17 个键，不是「两个键一个音节」）。
WANXIANG = {
    "智能ABC": "abc",
    "首道双拼": "shouda",
    "紫光双拼": "ziguang",
    "拼音加加": "pyjj",
    "国标双拼": "guobiao",
    "蓝天双拼": "lantian",
    "大牛双拼": "daniu",
}
# 用 base: 下规则的方案，原因见开头的说明。
SECTION_OF = {"蓝天双拼": "base", "国标双拼": "base"}
TONES = {"a": "āáǎà", "e": "ēéěè", "i": "īíǐì", "o": "ōóǒò", "u": "ūúǔù", "ü": "ǖǘǚǜ"}


def expand(match, repl):
    """Rime（Boost）的替换串：$N 是第 N 组，\\u 让后面一个字符变大写。"""
    out, upper, i = [], False, 0
    while i < len(repl):
        c = repl[i]
        if c == "$" and i + 1 < len(repl) and repl[i + 1].isdigit():
            piece = match.group(int(repl[i + 1])) or ""
            i += 2
        elif c == "\\" and i + 1 < len(repl) and repl[i + 1] == "u":
            upper = True
            i += 2
            continue
        else:
            piece = c
            i += 1
        if upper and piece:
            piece = piece[0].upper() + piece[1:]
            upper = False
        out.append(piece)
    return "".join(out)


def parse_rule(rule):
    op = re.match(r"[a-z]+", rule).group()
    delim = rule[len(op)]
    parts = rule[len(op) + 1:].split(delim)
    return op, parts[0], parts[1]


def apply_rules(forms, rules):
    """forms: {写法: 是不是 derive 分出来的}。xform、xlit 只改写法；derive 留下原来的，另加一个标成派生的。
    同一个写法两条路都能得到时算原有的。"""
    for rule in rules:
        op, a, b = parse_rule(rule)
        new = {}
        for f, derived in forms.items():
            if op == "xlit":
                g = f.translate(str.maketrans(a, b))
            elif op in ("xform", "derive"):
                g = re.sub(a, lambda m: expand(m, b), f)
            else:
                raise SystemExit(f"不支持的拼写运算：{rule}")
            if op == "derive":
                new[f] = new.get(f, True) and derived
                if g != f:
                    new[g] = new.get(g, True) and True
            else:
                new[g] = new.get(g, True) and derived
        forms = new
    return forms


def spell(syllable, rules):
    forms = apply_rules({syllable: False}, rules)
    return {f.lower() for f in forms if re.fullmatch(r"[a-z;][a-z;]", f.lower())}


def load_wanxiang(path, section):
    """读 wanxiang_algebra.yaml 里某一节（base、pro）下每个方案的 __append 规则。只认这个文件的写法，不是通用 YAML。"""
    schemes, current, name = {}, None, None
    for line in open(path, encoding="utf-8"):
        if re.match(r"^\S", line):
            current = line.split(":")[0].strip()
            name = None
            continue
        if current != section:
            continue
        m = re.match(r"^  (\S[^:]*):\s*$", line)
        if m:
            name = m.group(1)
            schemes[name] = []
            continue
        m = re.match(r"^\s+- (\S+)", line)
        if m and name:
            schemes[name].append(m.group(1))
    return schemes


def tone_forms(syllable):
    """音节的 5 种写法：轻声（照 Nova 的写法，ü 是 v）和 4 个声调（ü 写回 ü，声调标在 a/e 上，
    ou 标在 o 上，否则标在最后一个元音上）。万象词库里没有不带调的 ü，轻声写成 lü 会让规则漏掉它。"""
    s = syllable.replace("v", "ü")
    vowels = [i for i, c in enumerate(s) if c in TONES]
    if not vowels:
        return [syllable]
    if "a" in s:
        at = s.index("a")
    elif "e" in s:
        at = s.index("e")
    elif "ou" in s:
        at = s.index("o")
    else:
        at = vowels[-1]
    return [syllable] + [unicodedata.normalize("NFC", s[:at] + TONES[s[at]][t] + s[at + 1:]) for t in range(4)]


def wanxiang_spell(syllable, rules, section):
    """跑万象的规则，返回 {两个键: 是不是只由 derive 得到}。
    pro 的输入是 `音节;`（不带辅助码），取 `;` 前面的部分；base 的输入是音节本身，去掉末尾的声调数字。"""
    codes = {}
    for form in tone_forms(syllable):
        start = form + ";" if section == "pro" else form
        for f, derived in apply_rules({start: False}, rules).items():
            m = re.fullmatch(r"([a-zA-Z◯]+)\d?;.*" if section == "pro" else r"([a-zA-Z◯;]+?)\d*", f)
            if not m:
                continue
            code = m.group(1).replace("◯", ";").lower()
            if re.fullmatch(r"[a-z;][a-z;]", code):
                codes[code] = codes.get(code, True) and derived
    return codes


def build(counts, speller, prefer_primary=False):
    """两个音节落到同一对键时留词频高的。prefer_primary：只由 derive 得到的写法让给别的音节原有的写法
    （大牛双拼的 ui 另有一个 v 键，规则把 iang 也带上了，lv 就会被 liang 占掉）。"""
    table, per_pair, rank = {}, {}, {}
    for s in counts:
        codes = speller(s)
        for code in sorted(codes):
            derived = codes[code] if isinstance(codes, dict) else False
            per_pair.setdefault(code, set()).add(s)
            key = (not derived, counts[s]) if prefer_primary else (counts[s],)
            if code not in table or key > rank[code]:
                table[code], rank[code] = s, key
    return table, per_pair


def main():
    qp, outdir = sys.argv[1], Path(sys.argv[2])
    counts, zrm = {}, {}
    for line in open(qp, encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if f[0] == "s":
            counts[f[1]] = int(f[3])
            zrm[f[1]] = f[2]
    tables = {"zrm": ({code: s for s, code in sorted(zrm.items(), key=lambda kv: -counts[kv[0]])}, None)}
    for name, rules in SCHEMES.items():
        tables[name] = build(counts, lambda s, r=rules: spell(s, r))
    if len(sys.argv) > 3:
        rules = {sec: load_wanxiang(sys.argv[3], sec) for sec in ("pro", "base")}
        for name, pid in WANXIANG.items():
            sec = SECTION_OF.get(name, "pro")
            tables[pid] = build(counts, lambda s, r=rules[sec][name], sec=sec: wanxiang_spell(s, r, sec),
                                prefer_primary=True)
    for pid, (table, per_pair) in tables.items():
        if per_pair:
            shared = {code: syls for code, syls in per_pair.items() if len(syls) > 1}
            # 自然码里也落到同一编码的（lo 和 luo 都是 lo），Nova 本来就分不开，不算。
            real = {code: syls for code, syls in shared.items() if len({zrm[s] for s in syls}) > 1}
            for code, syls in sorted(real.items()):
                print(f"{pid}: {code} 同时是 {' '.join(sorted(syls, key=lambda s: -counts[s]))}，留 {table[code]}",
                      file=sys.stderr)
            if real:
                print(f"{pid}: {len(real)} 对键对到不止一个音节", file=sys.stderr)
        reached = {zrm[s] for s in table.values()}
        missing = sorted(s for s in counts if zrm[s] not in reached)
        if missing:
            print(f"{pid}: 打不出 {' '.join(missing)}", file=sys.stderr)
        d = outdir / pid
        d.mkdir(parents=True, exist_ok=True)
        (d / "keys.tsv").write_text("".join(f"{code}\t{s}\n" for code, s in sorted(table.items())), encoding="utf-8")


if __name__ == "__main__":
    main()
