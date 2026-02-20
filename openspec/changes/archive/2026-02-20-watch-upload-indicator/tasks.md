## 1. UploadIndicatorView 组件完善

- [x] 1.1 审查并确认 UploadIndicatorView.swift 的 3 方块布局、颜色逻辑、透明度逻辑符合 spec 要求
- [x] 1.2 确保指示器禁用交互（allowsHitTesting(false)），不拦截手势

## 2. BreathingAuraView 集成

- [x] 2.1 在 BreathingAuraView 的 body 中添加 UploadIndicatorView 叠加层（左下角定位，padding leading 12, bottom 8）
- [x] 2.2 验证指示器不遮挡底部时长文字和 "HEMORY" 品牌文字

## 3. 清理

- [x] 3.1 删除之前会话中在 UploadIndicatorView.swift 中创建的草稿代码（如有重复或不符合 spec 的部分），确保最终版本干净
