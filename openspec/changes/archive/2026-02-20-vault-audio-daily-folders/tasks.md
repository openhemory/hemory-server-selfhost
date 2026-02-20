## 1. 修改 filesystem.py 路径解析逻辑

- [x] 1.1 修改 `parse_audio_base_name()` 函数，返回值增加 `year` 字段（从 date_str 前 4 位提取）
- [x] 1.2 修改 `audio_dir_path()` 函数，生成路径从 `{user_id}/audio/{YYYYMM}/` 改为 `{user_id}/audio/{YYYY}/{MMDD}/`
- [x] 1.3 验证 `audio_file_path()` 和 `audio_metadata_path()` 函数正确使用新的 `audio_dir_path()`
- [x] 1.4 更新 `AUDIO_BASENAME_PATTERN` 正则表达式的注释，说明新的目录结构

## 2. 更新测试用例

- [x] 2.1 修改 `test_filesystem.py` 中 `test_parse_audio_base_name()` 测试，验证返回值包含 `year` 字段
- [x] 2.2 修改 `test_filesystem.py` 中 `test_audio_dir_path()` 测试，断言路径为 `{user_id}/audio/{YYYY}/{MMDD}/`
- [x] 2.3 修改 `test_filesystem.py` 中 `test_audio_file_path()` 测试，验证完整路径包含两层目录
- [x] 2.4 增加边界测试：跨年（如 20251231 → 2025/1231）、跨月（如 20260201 → 2026/0201）
- [x] 2.5 增加格式验证测试：无效 baseName（如 `2026129_143000`）应抛出 ValueError

## 3. 验证 ingest 链路兼容性

- [x] 3.1 运行 `test_ingest_audio.py` 测试，确保音频摄入流程正常
- [x] 3.2 手动测试：上传音频文件，验证文件写入到新路径 `audio/{YYYY}/{MMDD}/`
- [x] 3.3 手动测试：上传元数据，验证 JSON 文件写入到新路径
- [x] 3.4 验证 `write_audio_metadata()` 的文件锁逻辑在新路径下正常工作

## 4. 运行完整测试套件

- [x] 4.1 运行 `pytest vault/tests/` 确保所有测试通过
- [x] 4.2 检查测试覆盖率，确保新路径逻辑被覆盖
- [x] 4.3 修复任何因路径变化导致的测试失败

## 5. 文档更新

- [x] 5.1 更新 `filesystem.py` 的 docstring，反映新的路径格式
