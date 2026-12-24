---
name: worklog
description: >-
  Read, create, lint, and update Feishu research worklog documents (Algo, Data,
  Eval, Infra) under Research wiki, maintain worklog-index.md, and plot Training
  dynamics curves aligned with TensorBoard pinned metrics.
---

# worklog

本 Skill 是飞书研究记录的唯一规范、模版与工具源；目录与任务文档链接缓存维护在 `stepmind` 的 `~/.agent/memory/worklog-index.md`，缺失时用 `lark-cli wiki +node-list --as bot` 枚举 Research 根节点 `JUDDwn3a1iwiXSkp9LMcL9Ysned`。

## 1. 执行顺序（写入前必走）

1. **权限与身份检查**
   - 处于 `rexian` worker 会话（`REXIAN_CHILD=1`）时，飞书文档均为只读；禁止写入，须把一手证据与结论返回 `stepmind` 的主 `agy` 会话，由该会话作为唯一写入者统一记录。
   - 全部飞书读写显式传 `--as bot`；权限失败时立即停止并如实报告，禁止静默回退到 `--as user`。
   - 禁止把实验报告或草稿写入本地或远端磁盘（CLI 瞬时临时 PNG 与载荷须在当次操作完成后立即删除；正常训练日志、数据与 checkpoint 不受此限）。
2. **定位目标文档**
   - 查阅 `stepmind` 的 `~/.agent/memory/worklog-index.md`，缺失时用 `lark-cli wiki +node-list --as bot` 枚举 Research 根节点 `JUDDwn3a1iwiXSkp9LMcL9Ysned`。每个 task setting 仅维护一篇长期文档（跨分区、跨队列、跨日期复用，相关记录用链接关联），标题直接用 task setting 名称，不带日期、方法或 run ID。
   - 仅在枚举确认目标 task setting 不存在时，在对应方向（`Algo`、`Data`、`Eval` 或 `Infra`）的 `Exp Log` 节点下新建文档，并同步回填 `~/.agent/memory/worklog-index.md`。
3. **涉及训练时先出图**
   - 本次包含训练且存在 TensorBoard 事件目录时，先在 `ali` 运行 [scripts/plot_dynamics.py](./scripts/plot_dynamics.py) 生成对齐 TensorBoard 置顶指标的 PNG 与标量摘要（见第 4 节）。
4. **局部读取目标文档**
   - 用 `lark-cli docs +fetch --as bot` 只读取待修改区段（`--scope outline` / `section` / `range`）。同一日期条目的后续进展直接原地更新，不重复追加新条目；仅局部 patch 目标条目及直接摘要，不整篇覆盖，不自动重整旧条目。
5. **按模版起草并强制通过 Lint**
   - 严格套用第 3 节条目骨架与分区字段。
   - 写入飞书前，通过 stdin 运行本 skill 目录下的 [scripts/lint_worklog.py](./scripts/lint_worklog.py)（不落盘草稿；`agy` 下为 `~/.gemini/config/skills/worklog`，Pi 下为 `~/.pi/agent/skills/worklog`）：
     ```bash
     python3 <worklog-skill-dir>/scripts/lint_worklog.py <<'EOF'
     # 2026-11-22 WIP ...
     ...
     EOF
     ```
   - 有任意报错必须修完再写飞书。
6. **局部写入、插图与回读核验**
   - 用 `lark-cli docs +update --as bot` 局部写入；如有训练曲线图，用 `lark-cli docs +media-insert --as bot` 插入目标位置并立即删除本地和远端临时 PNG。
   - 发布后必须用 `lark-cli docs +fetch --as bot` 回读核验已发布内容，确认无格式损坏、缺图或漏字段。

---

## 2. 硬性写作与排版规则

### 事实与证据边界
- **日期核实**：按实际执行证据核实实验日期，最新已核实日期在前；禁止从 run 标签或文档修改时间推断，无法核实则明确标“未知”。
- **只记已发生事实**：只写已执行的设置、预算、实测结果与调查证据，**禁止写未来计划、建议或未执行方案**；缺测、失败与未知状态明确限定到具体 run 或 checkpoint，WIP 注明“结果待回传”。
- **一手引用**：每份记录独立引用 run、job、代码、数据和 checkpoint 的一手证据，不引用旧实验报告。
- **Commit 与哈希**：所有 commit SHA 统一写 **8 位短 SHA**，只记最终生效或实测版本，不内联开发过程的多条中间提交；默认不记录文件级 SHA256（仅排查一致性事故时写入 `References` 代码块）。

### 阅读层与溯源层分离
- **正文与表格禁区**：禁止出现 `/mnt/...` 等绝对路径、完整镜像地址、裸 URL、超过 8 位的 SHA、SHA256 或多句长段。
- **溯源集中存放**：完整路径、`exp_name`、`run_name`、镜像、8 位 commit 与最终生效配置集中放入 `Task setting` 固定基线代码块或条目末尾 `References` 的 `yaml` 代码块；条目沿用固定基线时注明“沿用 Task setting”即可，不重复抄录路径。

### 命名对齐与表格约束
- **实验目录与 `exp_name` / `run_name` 命名**：完整产物目录统一为 `<exp_name>/<run_name>_<train_job_id>`。`exp_name` 统一为 `<model>_<data>_<method>`（不含提交日期，按真实方法名如 `opsd`、`mopd`、`ptc-ppo`、`ptc-grpo`、`dtc-ppo`、`mix-ppo` 聚类，同模型同数据同方法的变体留在同一 `exp_name` 下）。无 `<tag>` 时 `run_name` 为 `<shape>_<MMDD>`，有 `<tag>` 时为 `<tag>_<shape>_<MMDD>`；`<shape>` 为 `{groups}x{fanout}_it{N}_lr{lr}`（无 `lr` 的 rollout-only 任务为 `{groups}x{fanout}_it{N}`），不再拼接 `wu` / `stale` / `tis`（完整超参以 `.runtime/<exp_name>/<run_dir>/run.json` 为准）；`<tag>` 默认为空，自定义须满足 `^[a-z0-9](?:[a-z0-9-]{0,22}[a-z0-9])?$`（1 至 24 字符，仅小写字母、数字与单个连字符 `-`，不含 `_` 且不能为 `<N>x<M>`），`<MMDD>` 为提交日期（CST，仅写在 `run_name` 中）。
- **第 1 列逐字对齐**：有实际 run 时，表格第 1 列必须与真实 `exp_name` 或 `run_name` 逐字对齐，不自造别名：
  - 同 `exp_name` 扫参：在表前写一行 `exp_name: <真实 exp_name>`，表内第 1 列写 `run_name`。
  - 同 `run_name` 跨实验：在表前写一行 `run_name: <真实 run_name>`，表内第 1 列写 `exp_name`。
  - 两者均不同：列标题写 `exp_name/run_name`，并在单格内分两行写（共享长前缀且列数较多时，可在表前声明公共前缀、表内写精确后缀）；**禁止拼成单行长串**。
- **表格使用边界**：表格仅用于 **2 组及以上** 对象的同字段并列对比，**禁止两列键值配置表**（如 `配置项 | 实际取值`）。单组验证直接用简短段落或 3 至 5 条列表。
- **表体规格**：常规对比表最多 4 列，纯数值指标表最多 6 列，建议不超过 10 行；不合并单元格、不铺底色、不用高亮框（callout）、不用装饰画板、不大面积加粗；说明列不超过 50 字；入口列单格最多 2 个短链且不换行堆叠。

### 行文、链接与标点
- **白话纯文本**：简短直白、控制篇幅（descriptive，直接写清做了什么、怎么跑的、结果是多少，不写过程流水账）；不生造抽象中文术语，必要技术词直接写英文（如 prompt、rollout、verifier、shell、reward、loss、checkpoint）；小标题用具体环节或模块命名。
- **短链格式**：外部链接统一写成 `dlc_link`、`tb_link`、`sb_link`、`git_link`、`eval_link` 等 `<type>_link` 短链。
- **图片不写 description / caption**：插入图片时禁止填写 `--caption` 或图片描述/alt 文本，图例、横轴与趋势说明统一写在正文段落中。
- **标点与禁用词**：标题使用纯文本，不加装饰分隔符；标题与正文不使用间隔点字符（`·`）；行文并列用“和”“与”或顿号，斜线只用于路径、URL、代码、指标标识与必要除法，乘法用 `×`；正文与表头**不使用“原始”一词**。

---

## 3. 文档与条目模版

### 顶层固定区（每篇 task setting 文档仅保留一份）

```markdown
# Task setting

任务与环境：[一两句白话说清任务形态、交互环境与目标]

固定基线与评估协议：[用短名写清长期不变的基线模型、算法/数据/系统版本与评估口径；完整路径放下方代码块，单次改动写入对应日期的 Recipe]

相关记录：[跨分区或关联 task setting 文档链接与简要说明；无则删掉本行]

```yaml
repo: /mnt/cpfs/...
init_ckpt: /mnt/cpfs/...
dataset: /mnt/cpfs/...
```
```

### 日期条目固定骨架（最新已核实日期在前）

```markdown
# YYYY-MM-DD [WIP 或 DONE] 实验目的

## Motivation

[一两句白话写清要验证的问题，以及和上一条实验的关系（附原条目链接）。]

## Recipe

[单组验证用简短段落或 3 至 5 条列表；2 组及以上受控对比再保留下表，保持其余设置与预算一致。]

| exp_name/run_name | 关键改动 | 状态 | 入口 |
|-|-|-|-|
| [真实 exp_name]  <br/>[真实 run_name] | 沿用固定基线 | [DONE] | [dlc_link、tb_link] |
| [真实 exp_name]  <br/>[真实 run_name] | [改动说明，不超过 50 字] | [WIP it180] | [dlc_link、tb_link] |

## Conclusion

[先直接给出实测核心指标（多组对比可用纯数值素表，最多 6 列）。]

[再简短说明结果是否符合预期与原因边界，区分实测事实与解释；具体列明缺失测量项，WIP 注明“结果待回传”，不写推测或后续计划。]

## Training dynamics

[涉及训练时贴出 scripts/plot_dynamics.py 生成的真实训练曲线（不给图片写 description / caption），在正文标明横轴（step / critic step）与图例颜色对应，附 tb_link 或 sb_link 并用一两句说明趋势与异常。]

[未训练时直接写“不适用：本次未训练”，按需记一句耗时、单测或资源核验结果。]

## References

链接：[按需填写 dlc_link、tb_link、sb_link、git_link 等短链，无则删掉本行]

```yaml
base: 沿用 Task setting（有变更时在下方列出）
repo: /mnt/cpfs/...
branch: ...
commit: 8位SHA
exp_name: ...
run_name: ...
config: ...
run_dir: /mnt/cpfs/...
ckpt_dir: /mnt/cpfs/...
```
```

### 四分区（Algo / Data / Eval / Infra）字段差异

| 分区 | `Task setting` yaml 重点 | `Recipe` 对比表列头 | `Conclusion` 必报实测 | `Training dynamics` 要求 | `References` 常见额外键 |
|---|---|---|---|---|---|
| **Algo** | `repo`、`init_ckpt`、`dataset` | `exp_name/run_name`、`关键改动`、`状态`、`入口` | reward、eval、loss、KL、grad、entropy、length（按问题选填） | 贴 `plot_dynamics.py` 曲线并附 `tb_link`/`sb_link`；未训练写不适用 | `init_ckpt`、`dataset`、`ckpt_dir` |
| **Data** | `repo`、`source_data`、`export_dir` | `exp_name/run_name`、`数据或规则改动`、`样本量与状态`、`入口` | 造题通过率、样本与 token 统计、门控/trial 得分；有训练时给同条件对比 | 涉及训练贴曲线；未训练写不适用 | `model`、`source_data`、`output_dir`、`log_dir` |
| **Eval** | `repo`、`benchmark`、`baseline_ckpt` | `exp_name/run_name`、`模型或协议改动`、`有效样本与状态`、`入口` | 实测得分、有效样本数与分母；环境报错/超时/无效样本单独列出 | 仅含训练时贴曲线；纯评估写不适用并可记耗时/重试统计 | `ckpt`、`endpoint`、`eval_out` |
| **Infra** | `repo`、`image`、`workload` | `exp_name/run_name`、`系统或配置改动`、`拓扑与状态`、`入口` | 吞吐、延迟、显存与稳定性实测；涉及训练时说明 loss/reward 精度一致性 | 涉及训练贴曲线核对收敛；未训练写不适用并可记时序吞吐/资源统计 | `image`、`log_dir` |

---

## 4. Training dynamics 画图与插图流程

画图脚本在 `ali` 上位于 `<worklog-skill-dir>/scripts/plot_dynamics.py`（`agy` 下为 `~/.gemini/config/skills/worklog`，Pi 下为 `~/.pi/agent/skills/worklog`），指标分组严格对齐 `ali:6006` TensorBoard 的自动置顶预设：

- **`rl` 预设（11 个置顶标量，分 4 图）**：
  - `reward.png`：`harbor_selected/overall/native_accuracy`、`harbor_selected/overall/penalty_turns/sample_rate`、`harbor_selected/overall/total_generated_tokens_per_sample/mean`、`harbor_selected/overall/total_turns_per_sample/mean`
  - `train.png`：`Actor-inner/grad_norm`、`iteration_time`
  - `critic.png`：`Critic-inner/loss`（横轴标为 `critic step`，不与 PPO iter 混淆）
  - `offpolicy.png`：`policy_rollout_version_gap/mean`、`sampling_logprob_diff`、`tis_clip_fraction/all_tis_clip_fraction_sample`、`tis_clip_fraction/all_tis_clip_fraction_token`
- **`mopd` 预设（12 个置顶标量，分 4 图）**：
  - `train.png`：`train/full_vocab_loss`、`train/top1_agree`、`train/actor_grad_norm`、`train/entropy/actor`
  - `rollout.png`：`rollout/tokens/mean`、`rollout/truncated_rate`、`rollout/policy_rollout_version_gap/mean`
  - `offpolicy.png`：`offpolicy/full_vocab_turn_logratio_mean`、`offpolicy/sampling_logprob_diff`、`offpolicy/tis_keep/all`
  - `system.png`：`system/fullyasync/pre_train_q`、`system/fullyasync/reject_rate`

### 标准执行步骤（ali 出图，stepmind 唯一写入，立即清理）

全部操作由 stepmind 的主 agy 会话协调。仅在 ali 生成曲线；使用 rexian 同步执行确定性命令，将 PNG 传到 stepmind 的瞬时 /tmp/wl_figs。禁止由 mac 或 worker 插图，禁止并发飞书写入者。Research worklog 的读取、写入与核验始终显式使用 --as bot；权限失败立即停止，不回退身份。

1. **从 stepmind 通过 rexian 在 ali 生成 PNG、标量摘要与置顶 tb_link**。ali 的系统 python3 已含 matplotlib 与 tensorboard；支持相对 run 目录、--layout grid、--smooth 0.6 与 --extra group=tag1,tag2：
   ```bash
   REXIAN=~/.gemini/config/skills/rexian/scripts/rexian
   "$REXIAN" --host ali --cwd /mnt/cpfs/cache/xuyucheng/runs/tensorboard --exec \
     'python3 ~/.gemini/config/skills/worklog/scripts/plot_dynamics.py /tmp/wl_figs runA=exp/run_a runB=exp/run_b --preset auto --summary --tb-url'
   ```
2. **将 PNG 传到 stepmind，并由 stepmind 插图后立即清理两端临时目录**。rexian --raw 返回确定性命令输出；用 base64 包装 tar 避免终端传输二进制。只传本次生成的 PNG；传输或插图失败也须立即清理两端目录，不自动重试：
   ```bash
   set -euo pipefail
   cleanup_figs() {
     rm -rf /tmp/wl_figs
     "$REXIAN" --host ali --cwd /tmp --exec 'rm -rf /tmp/wl_figs'
   }
   trap cleanup_figs EXIT
   mkdir -p /tmp/wl_figs
   "$REXIAN" --host ali --cwd /tmp/wl_figs --max-bytes 16777216 --raw --exec \
     'set -e; set -o pipefail; tar -czf - -- *.png | base64 -w0' \
     | base64 --decode | tar -xzf - -C /tmp/wl_figs
   OBJ_TOKEN="$(lark-cli wiki +node-get --node-token "<wiki_token>" --as bot --format json | jq -r '.data.obj_token')"
   (cd /tmp/wl_figs && lark-cli docs +media-insert --as bot --doc "$OBJ_TOKEN" --file ./reward.png)
   lark-cli docs +update --as bot --doc "<wiki_url>" --command block_move_after --block-id "<anchor_block_id>" --src-block-ids "<blk1,blk2,...>"
   cleanup_figs
   trap - EXIT
   lark-cli docs +fetch --as bot --doc "<wiki_url>" --scope section --start-block-id "<anchor_block_id>"
   ```
   docs +media-insert 仅接受底层 obj_token，不支持 wiki URL；图片固定插在文末，再用 block_move_after 移入 Training dynamics。--file 使用相对当前目录的 ./... 路径。禁止传 --caption 或图片描述。逐图记录返回的 block_id；插入后立即删除 stepmind 的 PNG，并核验内容与位置。
3. **正文说明**：不用图片 description 或 caption；在正文说明图例与真实 exp_name 或 run_name 的对应关系、横轴口径和曲线趋势。critic.png 的横轴为 critic step，不与 PPO iter 混淆。

每次修改 ~/.agent/memory/worklog-index.md 后，必须在 stepmind 执行 memory-ctl sync push，同步标题与链接；索引不因仅更新已有实验条目而重复改写。
