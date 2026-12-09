# Block Blast Lite 逆向分析与对比报告

- 分析日期：2026-12-07
- 目标包：`Block Blast Lite v1.1.5 (versionCode 1150)`，开发者 HungryStudio，包名 `com.blockblast.lite`
- 来源：Google Play 官方分片（base 102MB + arm64-v8a/en/xxhdpi/gamedatalib 四个 split，已通过 Play 匿名分发接口下载并校验 SHA1）
- 本地取证目录（不入库）：`E:\FunBlock Studio\block\work\reverse\bb_lite_unpack\`

> 结论先行：这是 **Cocos Creator 2.4 原生工程**（非 Unity）。资源与脚本整体被自定义 `HEK` 格式加密，引擎库叠加商用加固壳，**静态解包引擎/贴图/主配表不可行**；但其发牌/难度算法库 `libtask.so` 未加壳未 strip，**绝大部分玩法数值与算法配置已完整还原**（126 份流水线模板、165 个算法组件、42 种块形状 ID 池、按分数/章节的难度触发条件）。美术/音频直接复制存在版权风险，建议以「参数与时序复刻」方式落地。

---

## 1. 包体与引擎结构

| 项 | 值 |
|---|---|
| 引擎 | Cocos Creator 2.4 原生（`org.cocos2dx.javascript.AppActivity`，jsb-adapter、hot-update manifest 结构） |
| 资源组织 | `assets/assets/` 下 15 个 bundle：main、resources、class、mainTraits、mergeBlocks + 9 个 `*Trait` 特性包 |
| 脚本 | `assets/main/index.*.js`、`assets/src/settings.*.js` 等，全部 HEK 加密 |
| 防护 | HEK 加密（js/json/png/pkm），`libcocos2djs.so` 24MB 代码段被壳加密（section 名打乱为 `.note.gnu.*`、init_array 置零后由 RELATIVE 重定位补回、含 NIS 类安全库 `libnesec/libpglarmor`） |
| 明文可取 | 47 个 `.ogg` 音频；`ecpmconfig/`、`corridormapconfig/` 广告配置；`libtask.so`（算法库，3662 个函数符号，含中文组件名与 JSON 配置） |

### 静态脱壳尝试结论（已执行）
- 加密段熵 ≈ 8.0；全文件仅 1 处 zstd 帧魔数且无法解压，无有效 gzip/xz/lz4 帧，直接解压/识别格式不可行。
- `libcocos2djs.so` 的 8 个 init 函数（由 `R_AARCH64_RELATIVE` 在加载时写回 init_array，地址 0x18c1784/0x18c1c54/0x18a5cc8/0x18a6534/0x18a6c2c/0x1844f6c/0x188eaf4/0x189c820）经反汇编确认：构建 libc 导入跳板表（104 项）等运行时支撑，解密主体在其私有运行时内；导入表含 `mmap/mprotect/dlopen/dlsym` 与 `ZSTD_trace_*`。
- **静态路线到此为止**；如需引擎/贴图，需在设备上做运行时 dump（frida，待手机空闲）或验证 x86_64 分片后在 PC 模拟器上执行。

---

## 2. 发牌 / 难度算法（核心价值，来自 `libtask.so`）

### 2.1 六层发牌流水线

内嵌 JSON（`main = 900400001`），共 **126 份模板、37 种结构签名**。层级：

```
预处理层(500003) → 块池层(500004) → 选块层(500005) → 兜底层(500006) → 位置层(500007) → 打印层(500008)
```

每层挂载若干「执行特性」组件（600009–600033），组件再映射到一个 `logicCompId` 算法与可选触发条件。模板数量分布（按结构签名）：32/19/11/6/5/5/3/3/3/3/3/2/2/2/2/2/2/2/1×19 —— 即**少数基础流水线 + 大量参数/条件变体**，整体随进度逐层加挂（块池层最多叠加 9 级、选块层最多 3 组、并出现兜底层/位置层）。

### 2.2 块池体系（形状 ID 1–42）

- 全量形状编号 1–42（`连续块池 startBlockId..endBlockId`，取值组合 1/2/8 → 31/42）。
- **定向小池**（新手/简单阶段），如 `blocks=[1,2,3,4,5,6,9,15,27,28]`（10 种）、`[11,13,22,12,24,21,23,14,16,18,19]`（11 种）。
- **移除集合**：`removeBlockArr=[1,6,27,28,15,3,2,5,4,37,38,39,40,41]` + `refreshWeight=true`（中后期剔除简单块并刷新权重）。
- 块池排序 `sort = 0/1/2`；`将块池放入块池组 needFilter/needAdd`；连续块池构建多级供块器。

### 2.3 算法组件库（165 个，含中文语义）

| 类别 | 组件 | 关键参数 |
|---|---|---|
| 块池 | 连续块池、块池排序、将块池放入块池组、移除集合 | start/end 1–42、sort 0–2、needFilter/needAdd |
| 选块（难题注入） | 死亡难题 / 简单难题 / 困难难题 / 极端难题 / 直觉难题 | stateless 集合：简单 `[2,6,7,10,15,24,26,28,115,129]`、困难 `[11,12,13,14,132]`、极端 `[19,20,116]`、直觉 `[3,117,118,119]` |
| 防死局 | 随机无死亡 / 随机无死 | `replaceCount=2/3`（最多替换 2–3 个候选块）、`algoType=1–4`、stateless `[36,52,53,55,59,69,113]` |
| 修正 | 熵增3 / 熵增4 / 子母熵增3 | stateless 3 / 124 / 1，bit 开关 |
| 修正 | 聚拢算法、清盘算法plus、多消算法 | noDie、stateless `[42]` / `[5,138]` / `[27,30–33,47,56,133]` |
| 修正 | 限制高combo算法 | 22 个 stateless + `statelessIdDowngrade` 降级参数 |
| 修正 | 个性化参数化填空算法-限制熵减版 | stateless `[35,41,54,122,127]` |
| 修正 | 大面积填空、快速填空、随机填空、填空消除、滞留清除填空、全组合填空消除 | `index`/`blockGroup`/`clearState`、`ratios=[4,2,1]`、`remainNum=5`、`empty=40` |
| 终止 | 终止刷分（StopRefreshScore） | stateless `[60,123]` + 降级 |
| 复活 | 复活、复活算法 | stateless `[4]` / `[58,130]` / `[2]` |
| 位置 | 位置(namePos) | `pos = 0/1/2` |

### 2.4 动态难度（DDA）触发条件

条件组件 `1000500013/15/17/22/24`：

| 字段 | 取值 |
|---|---|
| highScore | 0 / 3000 |
| score | 2000 |
| chapterNum | 12 |
| clearState | 0/1 |

即：最高分跨过 3000、单局分达到 2000、章节 12 之后，才在块池/选块/兜底层挂载「死亡难题/困难难题/限制高 combo」等组件——**前期小池+简单针，后期逐步上强度**。

### 2.5 原生判定与评估函数（复刻依据）

- 棋盘：`BaseBoard::canPutBlockNew / getCanPutIds / canClearRowCols / convertToBinaryBoard / convertToDecimalBoard`（BaseBoard 共 70 个方法）。
- 评估：`AlgoBin::GetDeathRate`（死局率）、`getMinGameEdgeNum(WithClear)`（边缘最小空位）、`getClearPutAndNoPut`、`checkPutIdArrInBlocks`、`canPutBlockWithShape`；`getPuzzlePieceKey / Puzzle::getStatelessKey / FixedRandomUtil::shuffle`（确定性种子）。
- 选块算法族：`selectBlockHardHardIOS / selectBlockHardTwice / selectBlockHardLevel4 / selectBlockLessEdgeAndClear / selectBlockLessEqualEdgeAndClear(AndPos) / selectBlockCrossClearHard / selectBlockFillEdge / selectBlockNewClearBoard / AlgoSelectBlockAvoidClearBoard / AlgoSelectBlockStopRefreshScoreIOS …`
- 注册表：`Puzzle::registerStateless(string, id, fn)` + `runStatelessFunc<StatelessType>`，初始化调用点 0x26bac8 / 0x272944。

### 2.6 功能开关（Trait 包名直接暴露）

- `FirstEightGamesFixedBoardTrait`：前 8 局固定棋盘（新手保底）
- `HighWeightBoardAroundBlinkTrait`：高权重棋子可落区域四周闪烁
- `ComboButterflyBorderEffectTrait`：连击蝴蝶/彩带边框特效
- `ShowSSSWhenSkinChangeTrait`：换肤 SSS 演出
- `NoBannerAdNewUserByDaysTrait`：新用户 N 天免 banner
- `NewBottomOfferTrait`：底部运营 offer 位
- `AddUploadPicDrawCallV2Trait`：上传照片生成皮肤

---

## 3. 数值与配表

### 3.1 可直接读出的数值（来自 126 份模板）

- 池区间：startBlockId ∈ {1,2,8}，endBlockId ∈ {31,42}
- 防死局替换：replaceCount ∈ {2,3}
- 多消权重比：`ratios=[4,2,1]`；`remainNum=5`
- DDA 阈值：highScore 0/3000、score 2000、chapterNum 12
- 随机填空空盘阈值：`empty=40`
- 七连形状组合表：`g_arr1X7FillShapeCom / g_arr7X1FillShapeCom`（各 144B）、`g_arrFillCountCom`（1792B）、`g_arrSameFillCountShape`（320B）

### 3.2 广告变现配置（明文）

- `ecpmconfig/ecpm_config_<国家>.json`：23 个国家，按 AB 桶（bx####）分 `is`（插屏）与 `rv`（激励）eCPM，键为用户天龄档（1/2/5/17/73/100/100+），eCPM 随天龄递减（例：AU bx5724 rv 首日 $12.0 → 100+ 日 $5.5）。
- `corridormapconfig/corridor_factor_*.json`：按国家组（US / AU-CA-GB-JP-KR-NZ / BR…）+ AB 组 + adway 编号的「广告走廊」（连续插屏节奏）配置。
- 变现结构：常驻底部 banner + 插屏 + 走廊节奏；复活为单次激励入口。

### 3.3 音频清单（明文，47 个）

- 46 个短音效（0.10s–2.85s）+ 1 个 BGM 循环（30.08s，257KB）。
- 文件名为 UUID；取证目录 `ogg_out/`。可按响度/时长初筛（0.1–0.5s 多为点击/落子，0.9–2s 多为消行/连击/奖励，2.3–2.85s 多为结算/升级）。

### 3.4 未解出（HEK 加密）

- 主计分表与连击文案（JS 内）、粒子参数（bundle import JSON）、贴图/字体。
- 计分可通过录屏逐帧读分反推（消 1/2/3 行 + combo 现场校验）。

---

## 4. 美术与特效观测（截图 + 命名线索）

- 视觉基调：深海军蓝渐变底，8×8 暗格棋盘；方块为立体斜角（顶面高光/右侧暗面/底部投影），六色板（橙/紫/蓝/绿/黄/青）；顶部金币+皇冠 HUD、大号白色分数、三槽底栏、绿色圆角主按钮；像素 mascot。
- 已知演出（待录屏补参数）：
  - 落子/消行：块体碎裂 + 粒子、分数数字滚动
  - 连击：中央大字 + 蝴蝶边框（`ComboButterflyBorderEffectTrait`）
  - 高风险提示：可落区域四周闪烁（`HighWeightBoardAroundBlinkTrait`）
  - 换肤：SSS 展示演出
- 与当前项目差异：对方为真实录制素材（46 SFX），我方为 4 个合成音；对方有美术字体与多皮肤，我方为代码绘制 + 回退字体。

---

## 5. 与当前 Godot 项目对比

| 维度 | Block Blast Lite 1.1.5 | 当前项目（证据） | 差距结论 |
|---|---|---|---|
| 棋盘/底槽 | 8×8、3 块 | 8×8、3 槽（`scripts/rules/game_rules_config.gd:4-5`） | 一致 |
| 形状池 | 42 种（ID 1–42），按池分段供给 | 经典 5 种、收集关约 17 种（`game_rules_config.gd:39-46`、`scripts/modes/mode_catalog.gd:89-137`） | 多样性差距大；扩池需配合可解性验证 |
| 发牌 | 六层流水线 + 37 结构 + 165 组件 + DDA | 拒绝采样 + DFS 可解性（`scripts/rules/round_generator.gd:34-127`），无分层、无 DDA | 需引入「池过滤/排序/兜底/防死局替换」 |
| 防死局 | 随机无死亡 replace 2–3、死亡难题延迟注入、兜底层 | 必须可解 DFS 保底（`round_generator.gd:227-300`） | 策略不同：我方「永不死」，对方「控死局率」制造张力 + 复活 |
| 难度曲线 | highScore 3000 / score 2000 / chapter 12 分层 | <1500 分开屏光束供给（`scripts/main.gd` 内 game_state 375-394）、教学 1–2 关 | 可对标：按分数段切换池与算法 |
| 计分 | 主表未解（录屏反推） | 放置=格数×10；清除=格数×10×(1+0.5×(L−1))（`scripts/rules/scoring.gd:17-27`） | 待录屏校准倍率/连击奖励 |
| 连击 | 连击演出 + 蝴蝶边框 + 文案分级 | 分级赞语 + 光环（`scripts/ui/clear_praise.gd:6-9,54-99`） | 演出层级可再加一档 |
| 复活/广告 | 复活算法 + 广告走廊 | 首败自动复活 + 插屏、120s 冷却（`scripts/main.gd:1247-1273`、`scripts/ads/ad_service.gd:8,98-113`） | 结构接近，后续可做 eCPM 分国策略 |
| 落子演出 | 碎裂粒子 + 分数滚动 | Tween 闪→扫→碎 + 自绘粒子（`scripts/ui/move_feedback.gd:19-22,155-236,597-623`） | 已有骨架，可升级粒子/缓动/音画同步 |
| 音效 | 46 个真实 SFX + 30s BGM | 4 个合成音 + 合成乐（`scripts/audio/feedback_audio.gd:20-25,86-146`） | 差距最大项之一 |
| UI/字体 | 美术字体、皮肤系统 | 代码绘制、回退字体（`scripts/ui/block_art.gd:22-57`、`TYPOGRAPHY_DECISION.md`） | 字体与皮肤为独立议题 |

---

## 6. 升级建议（按优先级）

### P1 表现层（用户感知最强，改动集中）
1. **消行演出升级**：行→列顺序化清扫（先整行闪白约 60ms，再逐格碎裂/下落），连击叠加屏震与分数滚动（数字 tick 而非瞬变）。
2. **连击边框演出**：对标 `ComboButterflyBorderEffectTrait`，combo≥2 时棋盘四周加彩带/蝴蝶粒子流（自绘或 GPUParticles2D）。
3. **高危提示**：某块无任何可落点时，槽位红闪 + 可落区域高亮（参考 `HighWeightBoardAroundBlinkTrait`）。
4. **音效补齐**：至少 8 类事件音（落子/行消/列消/多消/连击升调/失败/复活/奖励），用现有合成器升级或录制自有素材；消行音随 combo 升调。
5. **分数动效**：HUD 分数滚动 + placement/clear 分层飘字（数据已在 `scoring.gd:48-54`）。

### P2 发牌系统（核心手感）
1. 引入「块池层 + 排序 + 兜底层」三件套：把 `round_generator` 的单一池改为 2–3 层过滤链（小池→全池→兜底替换）。
2. 防死局替换：对「三块全不可放」按 `replaceCount=2~3` 替换候选块（替代直接判负）；DFS 仅保留给教学/收集关。
3. 分数段 DDA：<1500 小池+简单算法；3000+ 引入移除简单块（removeBlockArr）与困难难题组件。
4. 形状池扩展：5 → 15–21 种起步（2–5 格全形状子集），跑可解性回归后再考虑全 42 池。

### P3 商业化（与当前广告模块对接）
1. 分国家 eCPM 配置 + 走廊节奏（结构参考，不复制其配置值）。
2. 复活改激励视频 + 冷却；新用户免 banner N 天作为留存开关。

---

## 7. 合规与风险

- **不直接搬运**对方贴图、音频、文案等资产：HEK 资产未解密，且直接复用有版权风险；落地方式为「参数/时序/结构复刻 + 自有资源」。
- 引擎/加固层的进一步解密仅在自有设备上做互操作性分析，产物用于理解协议与核对数值，不进入产品。

## 8. 后续工作

1. 手机空闲后：screenrecord 自动化试玩，逐帧提取消行/连击演出参数（时序、缩放、颜色、粒子数），并反推计分表。
2. （可选）运行时 dump：frida-gadget 注入设备导出解密 JS/贴图/粒子，仅用于核对视觉参数。
3. P1 表现层与 P2 发牌三件套落地 Godot 并回归。

## 附录：取证文件索引（本机，不入库）

- `E:\FunBlock Studio\block\work\reverse\bb_lite_unpack\apks\`：Play 官方 base + splits
- `libtask_json\cfg_*.json`：126 份发牌流水线模板
- `libtask_strings\`：算法库内嵌字符串片段
- `ogg_out\`：47 个明文音频
- `base_x\assets\ecpmconfig\`、`base_x\assets\corridormapconfig\`：广告配置明文
- `dispense2.py / playdl.py / dl_all.py`：Play 匿名分发下载工具链（可复用于同类分析）

## 9. 落地进度

### P1 表现层（2026-12-07 实现，待真机/桌面验收）
- `scripts/ui/move_feedback.gd`：交叉消除改为「先横扫行、再纵扫列」两拍（sweep 时长按是否交叉自适应）；新增 combo≥2 的蝴蝶边框演出（四翼蝶沿棋盘边缘环游 + 金色/水色光带，随 accent 时钟淡出，不延长输入锁）。
- `scripts/main.gd`：接入 `praise_requested` 播放赞语音效；托盘死块（无任何合法落点）红色脉冲提示（拖动/暂停/过场时隐藏）；`_try_show_game_over` 增加失败音。
- `scripts/audio/feedback_audio.gd`：新增合成音 `combo`（双音铃）与 `fail`（下行低鸣）；`play_praise(tier, combo)` 随赞语等级与连击升调。
- 回归：audio / rules / ui / terminal / mode-state / clear-color 六套 Godot 无头测试通过。

### P2 发牌系统（2026-12-07 实现，待验收）
- 发牌语义对齐竞品：经典/自由模式改为池式抽牌（`lite_tray_sampling`），不再强制整组三块可解；三块全无落点时按 `dead_tray_replace_count=2` 替换死块重抽，替换后仍全无落点才 Game Over（`game_state.gd` 补盘后新增死组判定）。
- 分数段 DDA：`late_pool_score=3000` 起移除简单形状（line3/step3/square4），并按 `late_weight_bias=1.6` 加权偏向大块（对应竞品的 removeBlockArr/权重刷新）。
- 形状池 5→15 种（3–5 格固定方向）；开局 1500 分内开屏辅助限定 `opening_shape_ids` 小池，保持有界搜索。
- 冒险/收集模式保留认证可解路径。
- 回归：19 套 Godot 无头测试全部通过。

---

## 10. 深度逆向：数值与关卡结构还原（2026-12-08）

在用户授权使用三星真机后，通过 frida-gadget 17.31（LIEF 给 `libmmkv.so` 增加 `DT_NEEDED libgadget.so`，listen 127.0.0.1:27042）注入进程，扫描 V8 堆中的 UTF-16 字符串并按 `cc._RF` 注册边界切分，直接还原出全部游戏 JS 模块源码（`ClassScoreInfo`、`ClassGuideInfo`、`RatioConfig`、`Default2000Config`、`AlgorithmBlockConfig`、`algoAtom`、`BlockConfig`、`Storage` 等）。

### 10.1 主计分表（ClassScoreInfo / ClassScore_Proxy）

- 放置分：`putPos.length`，即**每放置 1 格得 1 分**（教程第 3 步放 2×2 后分数为 4，真机验证一致）。
- 消除分（`classGuideStep >= 2` 后才启用；经典模式无引导门控）：
  - 单行（`eliminateRowColCount == 1`）：`10 × 连续消除次数(combo)`；
  - n≥2 行：`10 × combo × n × (n − 1)`（双行 = 20×combo，三行 = 60×combo，四行 = 120×combo）。
- 全清奖励：`getClearScreenScore() = 300`，仅在 `roundNum > 5`（第 6 回合起）生效。
- 单步总分 = 已有分 + 放置分 + 消除分 + 全清分 + 特殊块分（默认 0）。
- 连击计数（BlocksProducerTouch.computeContinuousEliminateTimes）：连续消除 combo+1；`unEliminateTimes >= comboAllowNoContinuousTimes` 时清零（实战等价：一次未消除即断连）。

### 10.2 发牌池权重（RatioConfig / NewRatioV1Config）

- 17 个分数段：`0-300 / 300-500 / 500-700 / 700-1000 / 1000-1400 / 1400-1800 / 1800-2200 / 2200-2500 / 2500-3000 / 3000-3800 / 3800-4500 / 4500-5200 / 5200-6000 / 6000-6800 / 6800-7600 / 7600-8400 / 8400+`。
- `RatioConfig`：每段 31 种形状（id 1–31），每项带 `weight` 与 `color`（1–7）；`NewRatioV1Config` 为 42 形状变体（由 `WeightScoreTbWayTrait` 切换）。默认走 31 形状表。
- 极低分段（0-300）权重最高的是 3×3 九格块（26）、5 连块（30/35）、3 连块（23），1×1 单格（30）与 2 连块（10/0）并存 —— 竞品开局即带大块与单格。
- 方块颜色 color1–7：`#5370e6 / #ebc13a / #9466d2 / #f0832e / #ce3938 / #50c449 / #51c1ed`（BlockConfig.originalBlockColor）。

### 10.3 形状几何（algoAtom blockInfos）

- 62 个矩阵：id 1–31 经典池（1–9 格）、32–42 扩展池（4–6 格）、101–111 收集大块（8–25 格，宽 2–5）。
- 关键形状：1=单格；2/3=二连；4/5=三连；6=L3；8=J4；9=2×2；10=T4；11=5 连；12/21/23/24=L5；13=3×3 九格；14/18=S/Z4；16/19/20/25=S/Z/T 竖版；26=T4 反向；17/22=四连/五连竖版。

### 10.4 固定开局棋盘（Default2000Config / DefaultNormalSurfaceTrait）

- `LevelConfigs` 共 **2000 张** 8×8 固定棋盘（每格 0=空、1–7=颜色 id），每张 `RequiredScore: 100`、`weightMin: 300 / weightMax: 700`、`levelParam` 循环 1–6。
- 消耗顺序：`classDefaultSurface` 记录已用序号，逐局取**下一个未用**的棋盘（首局 `defaultIndex=1` → 序号 0），全部用完后重置并进入随机态。
- 也就是说「前几局固定棋盘」实为按 1→2000 号顺序消耗；每局开局盘面就带有 20–31 个预置方块。

### 10.5 教程与章节

- 教程（ClassGuideInfo）：3 步固定盘面（竖三连缺口 → 横三连缺口 → 十字四向缺口），每步带 `save_arr`、`producerBlocks`（如第 3 步中槽 2×2 方块）、`move` 拖放坐标与目标分；`classGuideStep`/`classGuideTotalStep`/`isFinishedGuide` 三个存档键。
- 章节（ChapterConfig_Config / ChapterConfigInfo）：默认章节表 `configs/chapterCfg/NoTheme96Config`（96 章）、关卡表 `LevelConfigGameL49/61`；章节条件 `Way=score|collect` + `RequiredScore` / `RequiredCollections`；章节分 = 消除方块数 × 单块权重向上取整（`addBlocksEliminateEffectForChapter`）。
- 章节/关卡 JSON 位于加密 resources bundle，需进入章节 UI 才会解密进内存；本次未取（见待办）。

### 10.6 落地映射（Godot 项目）

| 还原项 | 落地位置 |
| --- | --- |
| 31 形状 + 17 段权重 + 按色发块 | `scripts/rules/classic_deck.gd`（ClassicDeck） |
| 2000 张固定开局盘 | `data/classic_boards.txt` + `ModeCatalog.classic_setup(board_cursor)` |
| 每格 1 分 / 10×combo 消除 / 全清 300 | `scripts/rules/scoring.gd`（competitor_scoring）、`game_state.gd`（全清奖励，第 6 回合起） |
| 竞品牌池抽样 + 死组替换 | `scripts/rules/round_generator.gd`（competitor_classic 时走 ClassicDeck） |
| 经典固定盘游标持久化 | `scripts/main.gd`（`classic_board_cursor`） |
| 7 色竞品调色板 | `config/default_rules.tres` + `game_rules_config.gd` 默认值 |
| 开关与数值 | `GameRulesConfig.competitor_classic / screen_clear_bonus / screen_clear_min_round` |
| 套件加固 | `tests/run_rules_tests.gd` 新增竞品计分/牌池/棋盘/全清奖励用例 |

- 经典与自由模式启用竞品计分与牌池；冒险/收集保持原认证与旧计分（FR-SCORE-01~05）。
- 回归：`tests/run_checks.py --suite all` 全绿（19 套，含 UI 588 检查与本地化 5858 检查）。

### 10.7 仍缺项

1. 章节 JSON（NoTheme96Config / LevelConfigGameL49/61）——需在真机进入章节 UI 后再 dump 堆内存。
2. 皮肤/盲盒与广告策略数值（gamecaches 下的 trait JSON 已可见文件名，未逐个解析）。
3. 服务端 trait 具体参数（默认实验组数据）——需要登录态请求或堆内继续挖掘。

## 11. 体验层还原（2026-12-08 第二批）

### 11.1 经典模式首局 3 步固定教程（ClassGuideInfo）

- 数据：`usr_data_guide_1..3` 三张固定盘全部还原（见 `scripts/rules/classic_guide.gd`）：
  - 第 1 步：中列 3 宽彩条 + 第 4 行缺口，中槽 3×1 横块补入 → 三列消除；
  - 第 2 步：三行彩条 + 第 2 列缺口，中槽 1×3 竖块补入 → 三行消除；
  - 第 3 步：十字盘 + 中心 2×2 缺口，中槽 2×2 方块补入 → 双行双列（四线）消除。
- 流程：经典首局进入教程，教程只接受能补线的落子；前两步不结算消除分（竞品 `classGuideStep < 2` 门控），第 3 步解锁；教程结束后在同一局继续无尽牌池发牌，之后才按 `classic_board_cursor` 消耗 2000 盘序列。
- 持久化：`classic_guide_step`（0-2 教程中 / 3 已完成）与 `classic_board_cursor` 一并写入存档白名单（修复了上一版游标键会被存档规范化丢弃的问题）。
- 测试加固：`run_rules_tests` 覆盖三步流程、锁定计分、拒绝非法落子、结束恢复三块与累计 130 分。

### 11.2 濒死 DDA 辅助（libtask 无死亡/兜底层）

- 死块替换从「整组全死才替换」改为「逐块替换无合法落点的方块」，仍受 `dead_tray_replace_count=2` 约束。
- 濒死兜底：可用空格 ≤ `danger_free_cells`（默认 18）时，被替换方块优先抽 3 格以内小形状（`ClassicDeck.pick_small` / 池内小形状）。
- 濒死重抽：托盘可放块数 ≥1 但 < `near_death_min_playable`（默认 2）时，整组重抽至多 `near_death_rerolls`（默认 2）次，保留可放块数/落点总数最优的一组；0 可放（全死盘）不做重抽，直接结束回合。
- 诊断：`danger_board`、`near_death_redraws`、`dead_replacements` 写入生成诊断。

### 11.3 全清庆祝与连击提示

- 全清（300 分奖励触发时）：棋盘金色闪光 + 金边描边（约 0.6s 衰减）、专属上行和弦合成音 `allclear`、`全清！+N 分` 通知、5.0 强度屏震。
- 连击提示沿用 P1 的赞语层（Combo/Perfect/Excellent/Unbelievable 分级 + 连击数 + 行数）与连击边框，本次未再改动。
- 本地化：新增 `全清！+%d 分`（中/英/法）。

### 11.4 验证

- `tests/run_checks.py --suite all` 19 套全绿（rules 新增教程/DDA 用例；UI 套件对教程态夹具做了显式退出）。

### 11.5 仍缺项（更新）

1. 章节 JSON（NoTheme96Config / LevelConfigGameL49/61）——需在真机进入章节 UI 后再 dump 堆内存。
2. 皮肤/盲盒与广告策略数值（gamecaches 下的 trait JSON 已可见文件名，未逐个解析）。
3. 服务端 trait 具体参数（默认实验组数据）——需要登录态请求或堆内继续挖掘。

## 12. 送分与 DDA 三件套（2026-12-08 第三批）

### 12.1 首轮 80% 清盘友好开局（FirstRoundSpiceOfferTrait）

- 源码规则（modules642/FirstRoundSpiceOfferTrait.js）：`roundNum == 1` 且 `random() > updateProbability(0.8)` 返回；否则把棋盘转成 BinaryBoard，若为空盘则 `algorithmList.unshift(ALGO_FILL_REPEAT)`（保证块组能填空/清盘的算法）。
- 概率状态机（modules642/_27877_f_ChangeFirstRoundSpiceOfferProbabilityTrait.js）：`firstRoundSpiceProbabilityData = {currentProbability: .8, lastGameRound: 0, hasTriggeredThisGame: false, skipNextGame: false, isEmptyBoardReplay: true}`；触发后未落子就重开（`hasTriggeredThisGame && isEmptyBoardReplay`）→ `skipNextGame = true` 且 `decreaseProbability()`；`getCurrentProbability()` 在 skipNextGame 时返回 0。
- 落地：经典/自由（竞品规则）第一个常规托盘若棋盘为空，按概率 0.8 走 `OpeningTraySupplier` 认证清盘友好组（`tray_source = first_round_spice`）；重开且触发后未落子 → 下一局概率归零并衰减（×0.8，下限 0.2），概率持久化在 `classic_spice_probability`。
- 注意：竞品的 offer 只在空盘触发；固定棋盘开局不会触发（与源码 `isEmpty()` 判断一致）。

### 12.2 棋盘重量守卫（ControlWeightTrait + BinaryBoard.getWeightValueObj）

- 源码规则（modules642/ControlWeightTrait.js）：`Min_W=370 / Min_Min_W=100 / Max_W=450`；每次 PostPreprocessing 计算棋盘重量 `W`，若 `(370 ≤ W ≤ 450) 或 W ≤ 100` 保持正常；否则 `algorithmList` 头部注入 `ALGO_SCORE`（送分算法）。
- 重量公式（modules442/BinaryBoard.js 完整移植到 `scripts/rules/board_weight.gd`）：基准 246，加「行填充数 × 该行空格的行向贴边数」与「列填充数 × 空格的列向贴边数」，减/加形状可放奖励 `a`（3×3 可放数 i、5×1 l、1×5 u；`i≥3 ? i+20 : 2i+10+l/3+3+u/3+3`），再按空格数 s 与 32 的差做 `/5`（s≥32 或 i>0）或 `/2` 修正。
- 落地：经典模式每轮补盘前计算重量（诊断 `board_weight`），出窗时以概率 1.0 注入清盘友好托盘（`tray_source = board_weight_assist`）；`board_weight_guard` 可整体关闭。
- 公式向量（测试固化）：空盘 -14.8、上半满盘 246、满盘 742。

### 12.3 复活救场

- 源码证据：libtask 复活组件使用专用 stateless 集合 `[4] / [58,130] / [2]`（复活后走独立算法，不沿用常规发牌）。
- 落地：`revive_after_failure` 成功后标记一次 `revive_rescue_pending`，下一个常规托盘走清盘友好认证组（`tray_source = revive_rescue`）；复活回滚时清除标记，只消费一次。

### 12.4 验证

- `tests/run_rules_tests.gd` 新增：重量公式三组向量、首轮送分（概率 1/0/非空盘）、重量守卫开/关、复活救场一次性消费。
- 其余套件（save/ui/localization/mode-state/ad-revive/terminal/leaderboard-navigation）保持全绿。

### 12.5 仍缺项

1. 章节 JSON（NoTheme96Config / LevelConfigGameL49/61）——需在真机进入章节 UI 后再 dump 堆内存。
2. 高连击压制（LimitHighComboTrait 的 22 stateless + downgrade 参数实现不在已提取 bundle 内）、反刷分（TerminateRefreshScore 触发条件为连续 4–10 轮重复同一组块，随机池下几乎不触发）——暂不复刻。
3. UCB 池过滤依赖服务端 ban_list；PeakDistribution 为 Beta 随机 5 算法权重调度，置信度低——不复刻。

## 13. HEK 资源解密与章节/守卫复刻（2026-12-09）

### 13.1 HEK 容器破解

- 所有资源（`main.js`、热更 JS、PNG、PKM、JSON、图集、DragonBones）文件头为 `HEK:` + 4 字节类型标记（`01 00 01 02` 代码 / `03 00 01 02` 资源），其后为 **16 字符循环 XOR 密钥 `65485d8a-8161-4c`** 加密。密钥由 PNG 已知明文（`89 50 4E 47…`）与前 16 字节 IHDR 结构反推、再经 480 张 PNG 的 IEND 尾与 JSON/gzip 校验确认。
- 解开后：PNG 为标准带调色板 PNG；JSON/图集/骨骼常为 gzip 流（`1f 8b`）；PKM 为标准 `PKM 10`；OGG 原本明文。`assets/assets/resources/config.*.json` 是 Cocos 资源索引，把 UUID 解压后可在 `import/` 找到章节、关卡、Trait、皮肤与 DragonBones 资源。
- 代码文件（type 01）在 XOR 之外还有一层 XXTEA/脚本加密，密钥在受壳保护的 `libcocos2djs.so` 内；静态未破解。玩法所需配置均已在 type 03 资源中取得，未继续攻壳。

### 13.2 章节与关卡还原

- `configs/chapterCfg/NoTheme96Config`：13×11 旅行地图，非 `-1` 节点恰为 96 个（3/4/1/8 四类节点），对应 96 关主线。
- `LevelConfigGameL49` / `LevelConfigGameL61`：均为 96 关；**地图完全相同**，仅收集目标总量不同（L61 更高），另有 5 处 `levelParam` 差异。每关含 `Map(8×8)`、`Condition(score_to_win|collect)`、`RequiredCollections`（101–106 六种收集键）与 `weightMin/Max`、`collectDense/Efficiency`。
- 已把两张表转为 `data/chapter_levels.json` 接入闯关；收集键按“每关实际需要的键位”映射到五类目标，地图 `100+` 格同时作为预置收集物与彩色块。第七节所述“需真机 dump 章节 JSON”待办由此关闭。

### 13.3 高连击与反刷分

- `libtask.so` 明文模板确认：`限制高combo算法` = statelessId 57（块池 2–42、选块层 57）；`终止刷分` = statelessId 8（块池 7–42、位置层“随机无死亡” replaceCount 3）。
- Trait 参数在服务端下发（本机会话中 `LimitHighComboTrait` / `TerminateRefreshScoreTrait` 均为 `undefined`，未启用）；字段结构来自 V8 属性表与 `TraitSafePropsMap`：`statelessId/blockGroup/useRatio` 与 `statelessIdDowngrade/blockGroupDowngrade/statelessIdDowngradeType`，反刷分为 `consecutiveRound/latestRound`。
- 项目以参数化守卫复刻：高连击（默认 13）与重复消除组合（默认连续 6 次）触发“最小可消线”降级托盘；阈值/开关均可在 `GameRulesConfig` 调整。

### 13.4 美术与特效

- PNG/PKM/DragonBones 明文可批量解出；例如 `ComboButterflyBorderEffectTrait` 的 `gameplay_combo_vfx` 为 30fps、51 帧（1.7 秒）骨骼动画，蝶翼含粉/绿/紫骨。
- 按既定合规口径**未把竞品贴图/音频写入项目**；已落地的是参数级还原：连击蝴蝶延长到 1.7 秒并采用金/绿/粉/紫四色轮换。后续如需自有美术，可用解密结果作配色/时序参考重新绘制。
