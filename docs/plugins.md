# Nova 插件格式（设计稿）

状态：草稿，未实现。

| 版本 | 插件类型 |
|---|---|
| 1.0.5.5 | 双拼方案、辅助码 |
| 1.0.6 | 第三方模型 |

## 原则

1. **插件只是数据。** 插件里只有码表、模型文件和一份 `manifest.yaml`，不能带 Lua、脚本或可执行文件。导入时发现这类文件就拒绝。
2. **内置方案也是插件。** 现有的 5 种打法、3 种辅助码，以及从万象继承的方案，都按同一格式打包进 app，和用户导入的走同一套代码。以后加方案不用改代码。
3. **两个平台同一格式。** 同一个插件文件夹在 macOS 和 Windows 上都能导入。
4. **第三方模型由用户自担风险。** Nova 不限制模型的大小和速度。导入时提示风险，由用户决定。

## 存放位置

| | 内置插件 | 用户插件 |
|---|---|---|
| macOS | `NovaSquirrel.app/Contents/SharedSupport/plugins/<id>/` | `~/Library/NovaSquirrel/plugins/<id>/` |
| Windows | `<安装目录>\plugins\<id>\` | `%APPDATA%\Nova\plugins\<id>\` |

用户插件和内置插件 `id` 相同时，用户插件优先。导入就是把文件夹（或 `.zip`）复制到用户插件目录，并通过校验。

## manifest.yaml

```yaml
id: shouda              # 小写字母、数字、- 和 _，全局唯一
type: shuangpin         # shuangpin | aux | model
name: 首道双拼           # 设置里显示的名字
version: 1.0.0
author: 某某
license: CC-BY-4.0      # 写进设置的插件详情；模型插件导入时显示
homepage: https://…     # 可选
source: rime-wanxiang v18.2.1   # 可选：数据来源
min_nova: 1.0.5.5       # 可选：最低 Nova 版本
files:                  # 插件里的每个文件和它的 SHA-256。不在列表里的文件导入时拒绝
  keys.tsv: 3f2a…
```

`type` 不同，必须有的文件也不同，见下面三节。

## 双拼方案插件（`type: shuangpin`）

Nova 内部始终用自然码编码。别家双拼是每两个键查一次表，得到音节，再从 `nova_quanpin.txt` 查出自然码编码，见 `lua/nova_quanpin.lua`。所以一份双拼方案就是一张「两个键 → 音节」的表。

**`keys.tsv`**：每行 `<两个键>\t<音节>`，UTF-8。

```
aa	a
ac	ao
uk	shuai
```

- 键只能是 `a`–`z` 和 `;`，正好两个。
- 音节写全拼，ü 写成 `v`（`lv`、`nve`）。
- 零声母音节（a、o、e 开头）也要列全，比如 `aa a`、`ah ang`。
- 同一对键只能对应一个音节。

**manifest 里另加的字段：**

```yaml
semicolon: true          # 方案用到 ; 键（如微软、搜狗）。默认 false
keymap:                  # 可选：设置里画键位图用（issue #31）
  initials: {zh: v, ch: i, sh: u}
  finals: {iu: q, ei: w, …}
```

**导入校验**（不通过就拒绝，并列出问题）：
- 覆盖 `nova_quanpin.txt` 里的全部音节。少了哪些，逐个列出。
- 没有重复的键对，没有表外的音节。
- 键对不和 Nova 保留的键冲突。

**和现有代码的改动：**
- `scripts/shuangpin_table.py` 改成按方案输出各自的 `keys.tsv`。现有的 flypy、mspy、sogou 照这个格式打成内置插件。万象的方案用它 `wanxiang_algebra.yaml` 里的拼写规则生成。
- `nova_quanpin.lua` 不再写死 `get_option("mspy")` 这类判断，改为读当前方案的 `keys.tsv` 和 `semicolon`。

**从万象继承的方案：** 智能ABC、首道、紫光、拼音加加、国标、蓝天、大牛、万象双拼。乱序17 只用 17 个键，不套用这个格式，不收。

## 辅助码插件（`type: aux`）

和现在内置的自然码、小鹤、墨奇三张表格式一样（`scripts/wanxiang/aux_tables.py aux` 的输出）。

**`aux.tsv`**：每行 `<字>\t<辅助码>`，几个辅助码用逗号隔开。

```
你	re
好	nz,nv
```

- 辅助码是 1–2 个小写字母。
- 一个字的辅助码在所有词里都一样。

**导入校验：**
- 覆盖词库里 99% 以上的字。没覆盖的字仍能打，只是不能用辅助码筛选。
- 列出缺码最多的 20 个常用字。

**选用后：** 和现在换辅助码一样，用 `nova_wx.base.txt` 加这张表，在本机重新生成词库（`NovaAuxGen.generate`）。

**从万象继承的方案：** 汉心、虎码、五笔、首右、首右+、万象。

**全拼也能用辅助码。** 设置的帮助页单独写一节，例子用全拼（`niRE`、`` ni`re `` 都是「你」）。

## 模型插件（`type: model`，1.0.6）

前提：PR #23（只加载 CPU 后端）和 PR #24（Llama 架构、中英混合分词）已合入。

**文件：**
- `model.gguf`：必须有。
- 分词器文件：架构需要时才有，文件名写在 manifest 里。

**manifest 里另加的字段：**

```yaml
arch: llama              # gpt2 | llama
tokenizer: tokenizer.json   # 可选
context: 512             # 可选：模型的上下文长度
eval:                    # 可选：作者自报的 nova-eval 成绩，导入时显示，Nova 不核实
  dataset: nova-eval v1
  exact: 0.8298
  strict: 0.7955
```

**导入时的提示：**

```
导入第三方模型

这个模型不是 Nova 官方提供的，请确认它来自你信任的来源。

· 模型文件由 Nova 直接读取并运行。来源不明的文件可能有安全风险。
· 模型越大，占用的内存越多，打字也可能变慢。Nova 不会替你限制。
· 模型的许可、效果和安全性，由模型作者和你自己负责，与 Nova 无关。
· 建议先用 nova-eval 跑分，和默认模型比较后再决定。

模型：<名称>  作者：<作者>  许可：<许可>  大小：<x> MB

[取消]  [我了解风险，导入]
```

**运行：**
- 设置里可以切换模型，随时能换回默认模型。
- 不限制内存和速度。
- 只有一条兜底：模型加载失败（文件损坏、架构不支持）时，退回默认模型，并在日志里记一条。

## 设置界面

- 「输入方式」和「辅助码」两个选项，列出全部可用的方案，内置和已导入的都列出。
- 新增「插件」页：
  - 列出已导入的插件，显示名称、类型、作者、许可、来源。
  - 提供「导入插件…」和「删除」。
  - 校验没通过时，在这里列出原因。

## 分发

**文件格式：** 插件以 `.novaplugin` 文件分发。它实际是一个 zip，解开后就是上面的插件文件夹，`manifest.yaml` 放在根目录。

**双击导入：**
- macOS：
  - 在 `Info.plist` 里声明 `UTExportedTypeDeclarations`，类型 id 为 `im.nova.plugin`，扩展名 `novaplugin`。
  - 同时声明 `CFBundleDocumentTypes`。
  - 由 `application(_:open:)` 接收文件。打开设置的「插件」页，校验后导入。
- Windows：
  - 安装器登记 `.novaplugin` 的文件关联。
  - 双击时运行 `WeaselDeployer.exe /importplugin "%1"`，打开设置的「插件」页，校验后导入。
- 设置里的「导入插件…」按钮也能选 `.novaplugin` 文件，或者选解开后的文件夹。

**公开插件仓库：** 在 GitHub 建 `nova-ime/nova-plugins`。
- 每个插件一个目录。
- CI 用和 Nova 相同的校验规则检查每个插件，并打出 `.novaplugin`，挂到 Releases。
- 内置方案的源数据也放在这里，Nova 构建时从这里取。
- 模型插件只收链接和 manifest，不收 `.gguf` 本体。原因是体积大，许可也各不相同。

## 升级迁移

内置方案改成插件后，老用户的选择要原样保留：
- 打法：现在的 layout 选项（`flypy`、`mspy`、`sogou`、`quanpin`，没设时是自然码），对应到同名的内置双拼插件 id。
- 辅助码：UserDefaults 的 `NovaAux`（`zrm`、`flypy`、`moqi`），对应到同名的内置辅助码插件 id。
- 只迁移一次，迁移后记一个标记。
- 升级后的打字结果必须和升级前逐字节一致。用三套回归评测验证：自然码、全拼、中英混输。
