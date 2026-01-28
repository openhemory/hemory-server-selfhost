export const LIBRARY_MEMBERS = ["Me", "Alex", "Sarah", "Mike"];

export const MOCK_SPEAKER_INSIGHTS = {
  "Alex": { summary: "Alex 在本次对话中主要扮演了引导者和决策者的角色。", quotes: ["用户不应该感知到后台的处理过程。", "这就是我想要的‘无感化’体验。"] },
  "Sarah": { summary: "Sarah 极具同理心，始终从用户视觉和情感体验出发。", quotes: ["总结报告我觉得可以分成几个卡片。", "没问题，屏幕我已经共享了。"] },
  "Mike": { summary: "Mike 保持了严谨的技术视角，虽然最初对“无感化”提出了风险预警。", quotes: ["如果网络中断，用户会以为应用卡死。", "技术上我们可以做后台处理。"] },
  "Me": { summary: "你在本次对话中思维活跃，提出的“Dynamic Island”参考方案为团队提供了思路。", quotes: ["我觉得我们可以参考 Dynamic Island 的设计。", "我也在线了。"] }
};

export const getSpeakerInsight = (name) => {
  const defaultInsight = { summary: `${name} 在本次对话中参与度较高，但AI尚未生成详细的风格画像。`, quotes: [] };
  return { ...(MOCK_SPEAKER_INSIGHTS[name] || defaultInsight), inLibrary: LIBRARY_MEMBERS.includes(name) };
};
