export const INITIAL_SUMMARY_DATA = {
  overview: "本次会议主要讨论了V2.0版本的核心交互逻辑，重点在于优化用户导入体验及丰富AI总结的维度。",
  actions: [
    { id: 1, text: "设计团队输出‘无感化导入’的高保真UI图", owner: "Sarah" },
    { id: 2, text: "技术团队评估后台音频处理的性能消耗", owner: "Mike" }
  ],
  decisions: [
    { id: 1, text: "确认取消全屏加载进度条，改为顶部状态栏提示" },
    { id: 2, text: "AI总结报告将包含：摘要、待办、决策、情绪四个维度" }
  ]
};
