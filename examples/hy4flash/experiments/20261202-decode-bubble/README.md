# HY4 Decode 图间空泡优化（2026-12-02）

本归档保存下午四卡实验实际使用的五个源码文件，以及两仓库补丁。
新分支基于本仓库最近活跃的 `codex/hy4-verify-fusions-20261125`
（`36171c25152120fff3c6cdcfc484610434e145d6`）。该分支尚不包含当前
HY4 模型源码，因此沿用其既有实验归档方式，不覆盖仓库旧 runner。
仅 checkout 本分支不会自动更换安装绑定或启用模型服务。

## 本次整理范围

| 优化 | 代码 | 行为及回退 |
| --- | --- | --- |
| Engram 与 metadata 重叠 | model_state.py、engram_ops.py、配套 vLLM model_runner.py | 当前批次提前准备 hash；单 worker 持久单线程在 D2H 完成后查表，主线程构建 metadata；回放前汇合并完成上传。保留异常收尾和同步回退。 |
| metadata 字段去重 | attention.py、model_state.py | 同一次纯 Decode metadata 构建内共享不可变请求字段；各缓存组仍保留独立元数据与缓存视图。ContextVar 在 finally 重置，不跨批次缓存。 |
| 延后等待精确 CPU 长度 | Ascend model_runner.py、model_state.py | 仅长序列纯 Decode、DFly、FULL 且实际捕获图没有 host update task/provider 时跳过等待和读取在途快照；CPU 长度继续填充，固定使用长图。保留异步 D2H/event，Eager、混合及不支持路径等待精确值。 |

三个优化均复用既有配置并自动判断能力，**未新增用户开关**。
`start_decode.sh` 保留实测命令，既有 Draft 图模式和三项 CANN Decode 配置均开启。
它包含实验环境的绝对路径、KV 回放及 profiler 配置，是命令证据；迁移时应先核对实际源码绑定和环境。
“默认启用”指支持路径自动进入优化，不能取消 Eager/混合等正确性回退。

快路识别兼容 vLLM 将 DFly 规范化为 `method=draft_model`、
`custom_method=dfly`；不能只检查 `method=dfly`，否则优化实际不会命中。
实际长图必须是无 tasks、无 provider_sizes 的 UpdatableGraph。
短图阈值读取已有 `_short_limit`，没有另设长度阈值。

## 源码与应用

`candidate/` 是最终实测源码；`baseline/` 是重叠优化前的五文件快照；
`source/` 是长度等待优化前的两文件快照，供未改动 producer 的 AST 回归检查使用。
`manifest.json` 记录每个文件的 SHA-256；candidate 与实测版本逐字节一致，未为整理改变计算或调度逻辑。
源码还含历史既有功能；本次新增范围以补丁为准，不能把整个文件视为新贡献。

分别在**匹配快照的 HY4 Ascend checkout**和**配套 vLLM checkout**中执行：

```sh
# Ascend checkout
git apply --check /path/to/20261202-decode-bubble/vllm-ascend.patch
git apply /path/to/20261202-decode-bubble/vllm-ascend.patch
# vLLM checkout
git apply --check /path/to/20261202-decode-bubble/vllm.patch
git apply /path/to/20261202-decode-bubble/vllm.patch
```

补丁不适用于本归档分支的旧生产树。应用前逐项比对 baseline 哈希，
并保留当前工作区；不得将五文件快照直接覆盖其他版本。配套 vLLM hook
负责传递当前 req_states，缺失时 Engram 提前准备不会发生。
已有原生 Engram CPU 库及其 ABI 仍是部署依赖，本归档不携带二进制。

## 实测结果与边界

目标负载：输入 131072、输出 1024、128 请求、并发 32、seed 1024、
prefix_cache、重复率 0.90；TP1/DP4/EP4、DFLY5、FULL_DECODE_ONLY。
只用物理 4–7 卡，容器逻辑编号为 0–3。
完整性能运行与独立稳态四 rank、batch8/padding8、3 秒 profiling 分开进行。

| 对照 | 完整性能 token/s | 四 rank 图间空泡中位数 ms |
| --- | ---: | --- |
| 等待跳过未命中的近邻对照 | 957.2214 | 3.597 / 3.888 / 4.472 / 4.155 |
| 最终等待跳过生效 | 986.2253 | 1.226 / 1.432 / 1.883 / 1.629 |

两次均 128 成功、0 失败，单次观察提升约 3.03%，不能视为稳定收益保证。
最初约 7.3 ms 缩短到上述范围是整条优化链的累计结果，不能全归因于最后一个补丁。
最终 metadata 约 99.5% 与设备工作重叠，D2H producer 仍在四 rank 各执行 32 次。
`evidence/` 保存逐 rank 分析、稳态确认、采集窗口和停止负载记录。
原始四卡 profiling 已另行交付，不上传大体积 trace/DB。

每 rank 固定 seed、greedy 128 token 重复探针相同，跨版本探针相同。
完整 128 请求输出仅 5 条相同、123 条不同，原因尚未完成归因，
因此不宣称整网精度通过。FULL→Eager 的精确快照消费已做 CPU/mock 回归，
尚无单独的对应设备场景验收结论。未恢复 AIME。

## 核对与测试

Engram 提前准备、异步 lookup 的 buffer 持有与异常汇合、metadata 的批次内
生命周期、DFly 识别、图能力判断、部分拒绝和 FULL→Eager 回退均已检查。
初期 113 服务器修复缺失原生库属于既有功能恢复，不作为本次 118 新算法补丁。
待精确长度的 producer、postprocess 和原 batch 分类调用保持不变。
metadata 去重额外限定无 Prefill；此前候选与实测快照还存在格式整理差异。

```sh
python -m pytest -q test_cpu_wait.py test_overlap.py test_preparation.py
```

测试仅需 pytest/numpy/CPU torch，按 AST 加载生产定义，不启动模型或 NPU。
它们不能替代整网精度与设备回退验证。发布时检查记录见 `verification.json`。
