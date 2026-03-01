# spec.local.worker.ops_performance-test

> Worker 性能测试：基准测量与趋势对比

## ADDED Requirements

### Requirement: 单任务耗时基准
性能测试 SHALL 测量不同音频时长下单任务预处理耗时，输出 JSON 格式结果。测试音频时长覆盖 30s、5min、30min 三个档位。

#### Scenario: 短音频处理耗时
- **WHEN** 输入 30s 音频文件进行预处理
- **THEN** 记录处理耗时（秒），输出到 JSON 结果文件

#### Scenario: 长音频处理耗时
- **WHEN** 输入 30min 音频文件进行预处理
- **THEN** 记录处理耗时（秒），输出到 JSON 结果文件

### Requirement: 内存峰值测量
性能测试 SHALL 使用 tracemalloc 测量任务处理期间的内存峰值。

#### Scenario: 内存峰值记录
- **WHEN** 处理一个 5min 音频任务
- **THEN** 记录内存峰值（MB），输出到 JSON 结果文件

### Requirement: 并发吞吐量测试
性能测试 SHALL 测量多任务并发处理的总吞吐量。

#### Scenario: 并发处理吞吐量
- **WHEN** 同时入队 N 个任务（N = max_concurrent_tasks）
- **THEN** 记录全部任务完成的总耗时和平均每任务耗时，输出到 JSON 结果文件

### Requirement: 性能测试可选运行
性能测试 SHALL 通过 pytest marker（`@pytest.mark.performance`）标记，默认不在 CI 中运行，需显式指定 `-m performance` 才执行。

#### Scenario: CI 默认跳过性能测试
- **WHEN** 执行 `pytest` 不带 `-m performance` 参数
- **THEN** 性能测试用例被跳过

#### Scenario: 显式运行性能测试
- **WHEN** 执行 `pytest -m performance`
- **THEN** 性能测试用例正常执行并输出结果
