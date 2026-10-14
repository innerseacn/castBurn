# 计划：把 acp_delegate 三条教训写入两个全局 AGENTS.md

## Context

排查 castBurn 会话中 3 次 acp_delegate 全部失败后（`del_mudq2jni_kc2v` 0-token 静默空跑、`del_mudqc4qc_dnpi` 离线机器上 30m 硬超时、`del_mudria2u_bg5g` resume 大历史挂死 30m），给出了三条建议。用户要求将这三条**分别**加入：

1. **全局** `~/.pi/agent/AGENTS.md`（pi 官方全局上下文文件位置，见 pi docs `usage.md:103` / `README.md:324`）——**尚不存在，需新建**
2. `~/case/.ocpi/agent/AGENTS.md`（ocpi 沙盒，17KB 已有内容，中文）——该环境**默认离线**，需按离线前提改写

## 三条建议（原始表述）

1. 派单前先测连通性，离线就别在任务里放联网步骤
2. 避免 `resumeFrom` 大历史会话（改为重新派一个带浓缩简报的小任务）
3. 0输出退出可能是达到 omlx 内存守卫上限，注意 subagent 上下文大小

## Approach

- **全局文件**：新建 `~/.pi/agent/AGENTS.md`，单一 `## acp_delegate 子代理注意事项` 小节，三条建议按原样记录，附实测证据关键值（11.5K tokens 触发守卫、35.6GB/37.4GB cap、50K tokens resume 0 输出、exit 143）。建议 1 保留"先探测"表述（全局机器联网状态不定）。
- **ocpi 文件**：在现有 `## 离线运行` 小节之后**插入**新小节 `## acp_delegate 子代理注意事项（默认离线）`，风格对齐该文件既有约定（中文、❌/✅ 列表、"实测教训"措辞）。按用户指示做离线适配：
  - 建议 1 改为"**默认按离线写任务书**"（不写联网步骤；需外部核实的项标注"不可核实+置信度"；仅在临时怀疑有网时探测一次）——依据：该文件已有 `PI_OFFLINE=1` 且 castBurn 实测 ally-proxy 也不通
  - 建议 2 原样适用（ocpi 同样跑本地 omlx `127.0.0.1:8004`，大 prefill 同样会撞守卫）
  - 建议 3 按用户反馈改写为"0 输出退出可能是达到 omlx 内存守卫上限，注意 subagent 上下文大小"，两文件均适用，补充 ocpi 特有事实：主会话与子代理共享同一本地 GPU/omlx 实例，显存互相挤占
- 只**追加/插入**，不动两个文件中任何既有内容（ocpi 文件其余 17KB 保持原样）。

## Files to modify

| 文件 | 操作 |
|---|---|
| `~/.pi/agent/AGENTS.md` | 新建（仅含一个小节 + 一行文件标题） |
| `~/case/.ocpi/agent/AGENTS.md` | 在 `## 离线运行` 小节末尾（`PI_OFFLINE=1` 段之后、`## Python 环境` 之前）插入新小节 |

## 拟写入内容（草案）

### 1. `~/.pi/agent/AGENTS.md`（新建全文）

```markdown
# 全局 Agent 说明

## acp_delegate 子代理注意事项

以下教训来自 2026-09 castBurn 项目中 acp_delegate 三连失败（本机模型走本地 omlx / Metal，显存有限，机器可能离线）：

1. **派单前先测连通性**：用 `curl -sI --max-time 5 https://www.google.com` 快速探测。离线时任务书不要包含联网/网页核实步骤，需外部核实的项标注"不可核实 + 置信度"；否则子代理会在重试网络上耗尽 30 分钟硬超时（exit 143 被强杀）。
2. **避免 `resumeFrom` 大历史会话**：resume 会把全部历史（可达 50K+ tokens）作为新 prompt 预填充，本地 omlx 的大 prefill 会被内存守卫拒绝或挂死（实测一次 50K tokens 的 resume 30 分钟 0 输出被强杀）。失败任务改为**重新派一个小任务**：把已完成的关键发现浓缩成简报写进新任务书，而不是恢复整个历史。
3. **注意 subagent 上下文大小**：子代理 0 输出退出（0 tokens / 0 output）可能是达到 oMLX prefill 内存守卫上限——保持子任务提示精简，主会话上下文大时先压缩再派单（主会话与子代理共享同一 GPU 显存，互相挤占）。实测 prompt ≈11.5K tokens 即触发 `oMLX prefill memory guard rejected ... safety cap 35.6GB (95% of metal_cap ceiling 37.4GB)`；确需大上下文时先调高 `iogpu.wired_limit_mb`（Metal 上限）或 omlx 内存守卫再派单。
```

### 2. `~/case/.ocpi/agent/AGENTS.md`（插入的新小节）

```markdown
## acp_delegate 子代理注意事项（默认离线，2026-09 实测教训）

本环境默认**离线**（`PI_OFFLINE=1`，且实测物理网络也可能不通），模型全部走本地 omlx（`127.0.0.1:8004`，Metal 显存上限 ~37.4GB）。acp_delegate 子代理曾因此三连失败（0-token 空跑 / 30m 超时 / resume 挂死），派单时遵守：

1. **任务书默认按离线写，不要包含联网步骤**
   - ❌ 不要写"web search 核实"、"访问某网站"之类步骤——默认不联网，子代理会反复重试网络直至 30 分钟硬超时（exit 143 被强杀）
   - ✅ 需要外部核实的项在任务书里显式标注"离线不可核实，给出结论 + 置信度即可"
   - ✅ 仅在临时怀疑有网时先探测一次（`curl -sI --max-time 5 https://www.google.com`），通了才把联网步骤写进任务书
2. **避免 `resumeFrom` 大历史会话**
   - ❌ 不要对失败的大任务直接 resume——全部历史（可达 50K+ tokens）会作为新 prompt 预填充，本地 omlx 的大 prefill 会被内存守卫拒绝或挂死（实测 50K tokens 的 resume 30 分钟 0 输出被强杀）
   - ✅ 改为重新派一个小任务：把已完成的关键发现浓缩成简报写进新任务书，而不是恢复整个历史
3. **注意 subagent 上下文大小**
   - ⚠️ 子代理 0 输出退出（0 tokens / 0 output）时，首先怀疑是达到 oMLX prefill 内存守卫上限
   - ✅ 保持子任务提示精简；主会话上下文大时先压缩再派单（主会话与子代理共享同一本地 GPU/omlx 实例，显存互相挤占）
   - 实测 prompt ≈11.5K tokens 即触发 `oMLX prefill memory guard rejected ... safety cap 35.6GB (95% of metal_cap ceiling 37.4GB)`；确需大上下文时，调高 `iogpu.wired_limit_mb` 或 omlx 内存守卫（或设为 aggressive）后再派单
```

## Steps

- [x] 1. 新建 `~/.pi/agent/AGENTS.md`，写入草案 1 全文
- [x] 2. 在 `~/case/.ocpi/agent/AGENTS.md` 中，于 `## 离线运行` 小节之后（`## Python 环境` 之前）用 insert 插入草案 2 小节
- [x] 3. 复核两个文件：新内容就位、ocpi 文件既有内容未被改动（重点核对插入点前后段落）

## Verification

- `read ~/.pi/agent/AGENTS.md` 全文核对
- `read ~/case/.ocpi/agent/AGENTS.md` 检查插入点前后（`## 离线运行` → 新小节 → `## Python 环境` 顺序完整，无重复、无丢失段落）
- 下次在两个环境启动 pi/ocpi 时，启动头部的 loaded context files 应包含对应 AGENTS.md
