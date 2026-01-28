export const MEETING_DETAIL_MOCK = {
  waveform: [15, 25, 20, 35, 45, 60, 80, 95, 70, 50, 30, 25, 40, 55, 75, 90, 100, 85, 60, 40, 30, 20, 15, 30, 45, 50, 40, 30, 20, 15, 25, 35, 45, 30, 20, 15],
  durationLabels: ["00:00", "07:30", "15:00", "22:30", "30:00", "37:30", "45:00"],
  highlights: [
    { index: 7, user: { name: "Alex", color: "bg-blue-500", letter: "A" }, text: "用户不应该感知到后台的处理过程。" },
    { index: 16, user: { name: "Sarah", color: "bg-purple-500", letter: "S" }, text: "总结报告我觉得可以分成几个卡片。" }
  ],
  quality: { score: 88, summary: "会议效率较高，核心决策链路清晰。" },
  memo: "本次会议正式确认了 V2.0 版本的“无感化导入”方案。",
  keyDecisions: ["确认取消全屏加载进度条", "AI总结报告将包含四个维度"],
  todos: [
    { id: 1, text: "输出无感化导入的高保真 UI", owner: "Sarah", done: false },
    { id: 2, text: "评估断网场景下的状态同步方案", owner: "Mike", done: true }
  ]
};
