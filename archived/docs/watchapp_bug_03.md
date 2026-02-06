# Bug 03: 分段录音未正确归组显示

## 问题描述

Watch App 的文件浏览界面（MemoriesListView）和播放界面（AuraPlaybackDetailView）没有正确加载和显示分段录音（子录音）。

## 根本原因

`RecordingViewModel.recordingGroups` 计算属性实现错误：

```swift
// 当前错误实现
var recordingGroups: [RecordingGroup] {
    recordings.sorted { $0.createdAt > $1.createdAt }.map { recording in
        RecordingGroup(mainRecording: recording, segments: [])  // ❌ segments 永远为空！
    }
}
```

**问题**：每个录音都被当作独立的主录音处理，`segments` 始终为空数组。没有根据 `baseName` 将分段录音归组。

## 文件命名规则

根据 `Recording.swift` 中的定义：
- 主文件：`yyyyMMdd_HHmmss.m4a`（不带后缀）
- 分段文件：`yyyyMMdd_HHmmss_01.m4a`, `yyyyMMdd_HHmmss_02.m4a`（带 `_01`, `_02` 后缀）

`Recording` 模型已有相关计算属性：
- `baseName`: 提取基础文件名（去除 `_01` 等后缀）
- `isSegment`: 判断是否为分段录音
- `segmentIndex`: 获取分段索引（0=主文件，1+=分段）

## 修复方案

修改 `RecordingViewModel.recordingGroups`，按 `baseName` 正确归组：

```swift
var recordingGroups: [RecordingGroup] {
    // 1. 按 baseName 分组
    var groupedByBase: [String: [Recording]] = [:]
    for recording in recordings {
        let base = recording.baseName
        groupedByBase[base, default: []].append(recording)
    }
    
    // 2. 构建 RecordingGroup
    var groups: [RecordingGroup] = []
    for (_, recordingsInGroup) in groupedByBase {
        // 按 segmentIndex 排序（0=主文件在前）
        let sorted = recordingsInGroup.sorted { $0.segmentIndex < $1.segmentIndex }
        
        guard let main = sorted.first else { continue }
        let segments = Array(sorted.dropFirst())
        
        groups.append(RecordingGroup(mainRecording: main, segments: segments))
    }
    
    // 3. 按主录音创建时间倒序排列
    return groups.sorted { $0.mainRecording.createdAt > $1.mainRecording.createdAt }
}
```

## 影响范围

- `MemoriesListView`: 列表显示分段数量（如 "3 parts"）
- `AuraPlaybackDetailView`: 播放时切换分段、显示总时长
- `RecordingGroup.totalDuration`: 计算总时长
- `RecordingGroup.totalCount`: 计算总分段数
- `RecordingGroup.allRecordings`: 获取所有录音用于播放

## 修改文件

- `Hemory Watch App/ViewModels/RecordingViewModel.swift`

## 测试验证

1. 录制超过 55 分钟触发自动切分
2. 检查 MemoriesListView 是否正确显示 "(N parts)"
3. 检查 AuraPlaybackDetailView 是否能切换分段播放
4. 检查总时长计算是否正确
