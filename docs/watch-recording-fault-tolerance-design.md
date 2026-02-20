# Watch App 录音容错方案设计（验证门控版）

## 1. 目标与约束

### 业务硬约束

1. 强杀后尽量保留全量内容，只允许损失最后极少部分
2. 恢复过程不能引入二次有损音质退化
3. 不增加录音期持续资源开销（不引入双编码器）

### 设计目标

- 先验证关键技术假设，再冻结实现方案
- 录音主链路保持单路、低复杂度、可回归
- 容错流程 deterministic，可验证、可监控

---

## 2. 已确认事实（来自 SDK）

### 2.1 AVAudioRecorder 的文件类型不是固定 M4A

在 Apple SDK 头文件中：

- `AVAudioRecorder.h` 明确写到：文件类型可通过 settings 的对应 key 设置；未设置时由扩展名推断。
- `AVAudioSettings.h` 提供 `AVAudioFileTypeKey`（watchOS 4.0+）。

因此，“AVAudioRecorder 一定只能输出 M4A”不是 SDK 层面的必然结论。

### 2.2 但 watch 真机是否稳定产出 ADTS 仍是待验证项

- API 能配置文件类型，不等于目标机型/系统组合一定稳定支持该编码+封装路径。
- 文档之前把 ADTS 产出写成既定事实，这是不严谨的，需要先做 Gate 验证。

---

## 3. 决策门（Gate）

### Gate G0：真机验证 AVAudioRecorder -> ADTS 可行性（必须先做）

在目标设备（Series 6/9/Ultra 2，目标 watchOS）执行最小实验：

1. 单路 `AVAudioRecorder`，AAC-LC 16k mono 48kbps
2. settings 明确指定 `AVAudioFileTypeKey = adts`（或等效 file type）
3. 录制 2~5 分钟，正常停止与强杀各 20 轮
4. 对产物做字节级校验：
   - 起始与连续帧存在 ADTS syncword（0xFFF）
   - 帧长字段可连续解析到文件末尾或末尾残帧
5. 播放验证：Watch 端 `AVAudioPlayer` 可直接播放
6. 上传验证：后端链路接受 `audio/aac`（或明确 remux(copy) 策略）

### G0 通过标准

- 结构正确率 100%
- 强杀恢复后可播放率 >= 99%
- 恢复过程仅“尾部截断”，无转码
- 录音期资源开销与当前单路 M4A 基线无显著上升

---

## 4. 方案分支

## Branch A（G0 通过）：单路 ADTS 主录音

### 核心策略

1. 主录音文件使用 `.aac`（ADTS）
2. 强杀恢复只做完整帧校验 + 尾部截断
3. 禁止 `AAC -> PCM -> AAC` 重编码恢复
4. `.m4a` 仅作为可选兼容输出，且仅允许无损 remux(copy)

### 恢复逻辑

- 连续解析 ADTS 帧，定位 `lastGoodOffset`
- `0 < lastGoodOffset < fileSize` 时只截断尾部损坏字节
- 不改动有效帧比特流

### 优点

- 最大化保留（通常仅损失最后残帧）
- 无二次有损
- 单编码器，不增加录音期持续开销

---

## Branch B（G0 不通过）：M4A 加固（保守回退）

### 核心策略

1. 保持单路 M4A 录音（不引入双 recorder）
2. 弱化“事后修复”，强化“前置落盘”
3. 采用短周期分段落盘（例如 10~30s，可配置）

### 设计要点

1. 每段通过正常 stop 写入完整 moov
2. 强杀时最多丢失当前未完成段
3. 损失上界由分段周期控制（可按体验与开销调优）
4. 继续保留 `M4ARepairService` 仅处理历史/边缘残文件

### 说明

- 该分支不能做到“理论上零损失”，但可把损失上界压到较小范围。
- 若业务要求“仅损失末尾极少量”，需把分段周期压缩并评估切分间隙与开销。

---

## 5. 对当前代码的影响范围

### 必改

1. `app/Hemory Watch App/ViewModels/RecordingViewModel.swift`
2. `app/Hemory Watch App/WatchAudioService.swift`
3. `app/Hemory Watch App/Models/Recording.swift`
4. 上传链路 content-type / 文件后缀判断逻辑

### 取决于分支

- Branch A：新增 ADTS 校验与截断恢复服务，`.aac` 成为主格式
- Branch B：分段策略参数化，缩短自动切分周期，收敛 m4a 修复路径

---

## 6. 验收门槛

### 功能

1. 正常录音产物可播放、可上传
2. 强杀后恢复成功率达到目标
3. 恢复后无二次转码

### 质量

1. 不出现“前段大面积丢失”
2. 不出现“修复成功但不可播放”的误判
3. 历史文件与新文件共存时 UI/上传逻辑稳定

### 性能

1. 录音期 CPU/电量与单路现状同量级
2. 不引入持续双编码器

---

## 7. 实施顺序

### Phase 0（1 天）

1. 完成 G0 验证代码与测试脚本
2. 输出结构化结论：通过/不通过 + 数据

### Phase 1（2~4 天）

- 按分支实施主链路改造（A 或 B）

### Phase 2（2~3 天）

1. 上传与播放全链路联调
2. 历史文件兼容回归
3. 灰度发布与监控

---

## 8. 结论

当前不再把“AVAudioRecorder 可直接稳定输出 ADTS”当作既定事实。

最终方案改为**验证门控决策**：

1. 先做 G0 真机验证
2. G0 通过走 Branch A（ADTS 主录）
3. G0 不通过走 Branch B（M4A 加固）

这样可以在不牺牲工程确定性的前提下，尽可能满足“最大保留、无二次有损、不开双编码器”的业务要求。
