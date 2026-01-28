export const PERSONAS_DATA = [
  {
    id: 1,
    name: "我 (Me)",
    role: "Owner",
    meetings: 156,
    voiceId: "v_001",
    color: "bg-blue-500",
    traits: "逻辑清晰",
    avatar: "https://images.unsplash.com/photo-1535713875002-d1d0cf377fde?q=80&w=200&auto=format&fit=crop",
    closeness: 100,
    topics: ["产品方向", "团队协作"],
    conversations: [
      { id: "conv-01", title: "季度 OKR 对齐", time: "2024-07-12T15:00:00" },
      { id: "conv-02", title: "多端体验复盘", time: "2024-06-28T10:30:00" }
    ]
  },
  {
    id: 2,
    name: "Alex",
    role: "Product Manager",
    meetings: 42,
    voiceId: "v_023",
    color: "bg-indigo-500",
    traits: "掌控全局",
    avatar: "https://images.unsplash.com/photo-1508214751196-bcfd4ca60f91?q=80&w=200&auto=format&fit=crop",
    closeness: 92,
    topics: ["路线图", "需求优先级", "客户反馈"],
    conversations: [
      { id: "conv-11", title: "产品需求评审会 - V2.0", time: "2024-07-08T09:00:00", recordingId: 1 },
      { id: "conv-12", title: "用户体验路径梳理", time: "2024-06-20T14:00:00", recordingId: 5 }
    ]
  },
  {
    id: 3,
    name: "Sarah",
    role: "Lead Designer",
    meetings: 38,
    voiceId: "v_045",
    color: "bg-purple-500",
    traits: "极具同理心",
    avatar: "https://images.unsplash.com/photo-1524504388940-b1c1722653e1?q=80&w=200&auto=format&fit=crop",
    closeness: 88,
    topics: ["信息架构", "设计系统", "用户访谈"],
    conversations: [
      { id: "conv-21", title: "设计风格头脑风暴", time: "2024-07-05T11:00:00", recordingId: 2 },
      { id: "conv-22", title: "用户体验路径梳理", time: "2024-06-25T16:00:00", recordingId: 5 }
    ]
  },
  {
    id: 4,
    name: "Mike",
    role: "Tech Lead",
    meetings: 25,
    voiceId: "v_089",
    color: "bg-green-500",
    traits: "严谨务实",
    closeness: 80,
    topics: ["性能优化", "接口规范"],
    conversations: [
      { id: "conv-31", title: "硬件堆叠架构初审", time: "2024-07-02T15:30:00", recordingId: 4 },
      { id: "conv-32", title: "产品需求评审会 - V2.0", time: "2024-06-18T10:00:00", recordingId: 1 }
    ]
  },
  {
    id: 5,
    name: "Lisa",
    role: "Ops",
    meetings: 33,
    voiceId: "v_102",
    color: "bg-amber-500",
    traits: "执行力强",
    closeness: 76,
    topics: ["发布窗口", "告警降噪"],
    conversations: [
      { id: "conv-41", title: "Q4 营销预算对齐", time: "2024-07-03T09:30:00", recordingId: 6 }
    ]
  },
  {
    id: 6,
    name: "Kevin",
    role: "Sales",
    meetings: 52,
    voiceId: "v_118",
    color: "bg-rose-500",
    traits: "善于沟通",
    avatar: "https://images.unsplash.com/photo-1544723795-3fb6469f5b39?q=80&w=200&auto=format&fit=crop",
    closeness: 85,
    topics: ["客户续约", "方案讲解"],
    conversations: [
      { id: "conv-51", title: "午餐闲聊：AI的未来", time: "2024-07-09T13:00:00", recordingId: 99 },
      { id: "conv-52", title: "Q4 营销预算对齐", time: "2024-06-15T09:00:00", recordingId: 6 }
    ]
  },
  {
    id: 7,
    name: "Chen",
    role: "Data",
    meetings: 27,
    voiceId: "v_126",
    color: "bg-cyan-500",
    traits: "数据驱动",
    closeness: 72,
    topics: ["指标体系", "埋点方案"],
    conversations: [
      { id: "conv-61", title: "个人灵感记录", time: "2024-06-27T15:00:00", recordingId: 3 }
    ]
  },
  {
    id: 8,
    name: "Nancy",
    role: "HR",
    meetings: 18,
    voiceId: "v_133",
    color: "bg-pink-500",
    traits: "温暖细腻",
    closeness: 64,
    topics: ["招聘节奏", "培训"],
    conversations: [
      { id: "conv-71", title: "午餐闲聊：AI的未来", time: "2024-06-12T11:30:00", recordingId: 99 }
    ]
  },
  {
    id: 9,
    name: "Tom",
    role: "QA",
    meetings: 21,
    voiceId: "v_147",
    color: "bg-lime-500",
    traits: "细致严谨",
    closeness: 70,
    topics: ["用例补全", "冒烟节奏"],
    conversations: [
      { id: "conv-81", title: "硬件堆叠架构初审", time: "2024-06-30T14:00:00", recordingId: 4 }
    ]
  },
  {
    id: 10,
    name: "Eva",
    role: "Marketing",
    meetings: 44,
    voiceId: "v_154",
    color: "bg-orange-500",
    traits: "创意丰富",
    avatar: "https://images.unsplash.com/photo-1524504388940-b1c1722653e1?q=80&w=200&auto=format&fit=crop",
    closeness: 83,
    topics: ["内容节奏", "新品发布"],
    conversations: [
      { id: "conv-91", title: "Q4 营销预算对齐", time: "2024-07-01T10:00:00", recordingId: 6 }
    ]
  },
  {
    id: 11,
    name: "Jack",
    role: "Support",
    meetings: 12,
    voiceId: "v_167",
    color: "bg-slate-500",
    traits: "耐心倾听",
    closeness: 58,
    topics: ["工单升级", "FAQ"],
    conversations: [
      { id: "conv-101", title: "工单升级复盘", time: "2024-06-22T16:30:00" }
    ]
  }
];
